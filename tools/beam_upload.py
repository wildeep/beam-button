#!/usr/bin/env python3
"""Upload an image or GIF to a BEAM button over Bluetooth LE.

Implements the transfer sequence documented in docs/protocol.md (from the
official Android app, version 1.8.5). By default it only prints the plan:
every message it would write, in order. Nothing touches Bluetooth unless you
pass --send.

Usage:
    python3 tools/beam_upload.py photo.png                 # print the plan
    python3 tools/beam_upload.py photo.png --jpeg out.jpg  # also save the JPEG
    python3 tools/beam_upload.py anim.gif                  # GIF: one JPEG per frame
    python3 tools/beam_upload.py photo.png --send          # really upload

Bluetooth only works from the macOS Terminal app, not from Claude's shell.

With --send, the tool first reads and prints the values it's about to
overwrite (a0001, a0007, and for a GIF d0003 and d0005), so they can be
restored. It refuses a GIF if the button's clip count (d0001) is 0 or less,
because the new clip could replace a stored one. It never writes to the characteristics that erase, unpair, or
delete content.
"""

import argparse
import asyncio
import io
import secrets
import sys
import time
from dataclasses import dataclass
from datetime import datetime

from PIL import Image, ImageOps, ImageSequence

# Characteristics, from docs/protocol.md. Short name -> full UUID.
CHARS = {
    "a0001": "72530001-742a-4d46-b9da-685278cf4f1a",  # ACTIVATE_ENTITY
    "a0006": "72530006-742a-4d46-b9da-685278cf4f1a",  # FREE_SPACE
    "a0007": "72530007-742a-4d46-b9da-685278cf4f1a",  # CONFIG_ID
    "d0001": "99ce0001-4d11-4477-b0fc-cf126889724c",  # GIF_COUNT
    "d0003": "99ce0003-4d11-4477-b0fc-cf126889724c",  # GIF_ID
    "d0005": "99ce0005-4d11-4477-b0fc-cf126889724c",  # FRAME_COUNT
    "e0001": "5cee0001-f17a-43c4-b4c6-1771fca1bc8f",  # DATA_CONTROL
    "e0002": "5cee0002-f17a-43c4-b4c6-1771fca1bc8f",  # DATA_TRANSFER
    "e0003": "5cee0003-f17a-43c4-b4c6-1771fca1bc8f",  # SEGMENT_SIZE
}
# The only characteristics this tool may write. Anything else is a bug.
WRITABLE = {"a0001", "a0007", "d0003", "d0005", "e0001", "e0002"}

SIZE = 400                 # display is 400x400
EXPECTED_SEGMENT_SIZE = 4096
CHUNK = 20                 # bytes per e0002 write, as the app sends
MAX_GIF_FRAMES = 24        # GIF clip limit from the entity manager dump
FILE_SINGLE, FILE_GIF = 1, 3


# --- Encoding ---------------------------------------------------------------

def le(value: int, length: int) -> bytes:
    return value.to_bytes(length, "little")


def stm32_crc32(data: bytes) -> int:
    """CRC as computed by the app (and the STM32 CRC unit).

    Polynomial 0x04C11DB7, initial value 0xFFFFFFFF, no reflection, no final
    XOR. Data is zero-padded to a multiple of 4 and fed as little-endian
    32-bit words, most significant bit first.
    """
    if len(data) % 4:
        data = data + bytes(4 - len(data) % 4)
    crc = 0xFFFFFFFF
    for i in range(0, len(data), 4):
        crc ^= int.from_bytes(data[i:i + 4], "little")
        for _ in range(32):
            crc = ((crc << 1) ^ 0x04C11DB7) if crc & 0x80000000 else (crc << 1)
            crc &= 0xFFFFFFFF
    return crc


def flatten(frame: Image.Image) -> Image.Image:
    """RGB, with any transparency drawn over a black background."""
    if frame.mode in ("RGBA", "LA", "P", "PA") and (
            frame.mode != "P" or "transparency" in frame.info):
        rgba = frame.convert("RGBA")
        background = Image.new("RGBA", rgba.size, (0, 0, 0, 255))
        return Image.alpha_composite(background, rgba).convert("RGB")
    return frame.convert("RGB")


def to_jpeg(frame: Image.Image, quality: int) -> bytes:
    """Square-crop to 400x400, rotate 180 degrees, encode as baseline JPEG."""
    img = ImageOps.fit(flatten(frame), (SIZE, SIZE), Image.LANCZOS)
    img = img.rotate(180)
    out = io.BytesIO()
    img.save(out, "JPEG", quality=quality)
    return out.getvalue()


def load_frames(path: str):
    """Return (is_gif, [(jpeg_bytes, duration_ms), ...])."""
    src = Image.open(path)
    count = getattr(src, "n_frames", 1)
    # A JPEG can hold extra pictures (MPO), such as a depth map. Use the main one.
    if count == 1 or src.format in ("JPEG", "MPO"):
        # Phones often store photos unrotated plus an orientation tag.
        return False, [(to_jpeg(ImageOps.exif_transpose(src), 85), 0)]
    if count > MAX_GIF_FRAMES:
        sys.exit(f"{count} frames; the button holds at most {MAX_GIF_FRAMES} per clip.")
    # The iterator reuses one image object, so encode each frame as it comes.
    out = []
    for f in ImageSequence.Iterator(src):
        duration = int(f.info.get("duration") or 100)
        out.append((to_jpeg(f, 55), duration))
    return True, out


# --- The plan ---------------------------------------------------------------

@dataclass
class Step:
    op: str              # "write", "read", "notify"
    char: str            # short name
    data: bytes = b""
    delay_ms: int = 0    # wait before this step
    note: str = ""
    expect: int = None   # for reads: expected little-endian value


def file_steps(jpeg: bytes, segment_size: int):
    """Segments of one file, then the verify message."""
    # Delays copy the app's SlotUploadHelper timers.
    steps = []
    for offset in range(0, len(jpeg), segment_size):
        seg = jpeg[offset:offset + segment_size]
        steps.append(Step("write", "e0001", b"\x02" + le(offset, 4),
                          100 if offset == 0 else 250,
                          f"start segment at offset {offset}"))
        last = 0
        for i in range(0, len(seg), CHUNK):
            n = i // CHUNK
            # 100 ms before the first chunk, then 4 ms, and 10 ms after every fifth.
            delay = 100 if n == 0 else (10 if n % 5 == 0 else 4)
            steps.append(Step("write", "e0002", seg[i:i + CHUNK], delay, "chunk"))
            last = n
        steps.append(Step("write", "e0001", b"\x03" + le(stm32_crc32(seg), 4),
                          10 if last % 5 == 4 else 4,
                          f"end segment, {len(seg)} bytes"))
    steps.append(Step("write", "e0001",
                      b"\x04" + le(0, 4) + le(len(jpeg), 4) + le(stm32_crc32(jpeg), 4),
                      250, f"verify file, {len(jpeg)} bytes"))
    return steps


def build_plan(is_gif, frames, content_id, segment_size, now):
    seg_read = Step("read", "e0003", note="segment size",
                    expect=segment_size)
    steps = []
    if not is_gif:
        jpeg, _ = frames[0]
        steps += [
            Step("notify", "e0001", note="turn on notifications"),
            Step("write", "e0001", b"\x06", note="request transfer"),
            Step("write", "e0001",
                 bytes([1, FILE_SINGLE]) + le(len(jpeg), 4) + le(content_id, 8),
                 note="start transfer, single image"),
            seg_read,
        ]
        steps += file_steps(jpeg, segment_size)
        steps.append(Step("write", "e0001", b"\x05", note="end transfer"))
    else:
        steps += [
            # The app writes the GIF ID twice.
            Step("write", "d0003", le(content_id, 8), note="GIF ID"),
            Step("write", "d0003", le(content_id, 8), note="GIF ID again"),
            Step("write", "d0005", le(len(frames), 1), note="frame count"),
            Step("notify", "e0001", note="turn on notifications"),
            Step("write", "e0001", b"\x06", note="request transfer"),
            Step("write", "e0001",
                 bytes([1, FILE_GIF]) + le(len(frames), 4) + le(content_id, 8),
                 note="start transfer, GIF (size field holds the frame count)"),
        ]
        for n, (jpeg, duration) in enumerate(frames):
            steps.append(Step("write", "e0001",
                              b"\x01\x01" + le(len(jpeg), 4) + le(content_id, 8)
                              + le(n, 1) + le(duration // 10, 2),
                              250 if n else 0,
                              f"start frame {n}, {duration} ms"))
            steps.append(seg_read)
            steps += file_steps(jpeg, segment_size)
            steps.append(Step("write", "e0001", b"\x05\x01", note=f"end frame {n}"))
        steps.append(Step("write", "e0001", b"\x05\x03", 250, note="end GIF"))
    steps += [
        Step("write", "a0007", le(now, 4), 250, "config ID = current Unix time"),
        Step("write", "a0001", le(content_id, 8), note="activate: show the content"),
    ]
    bad = {s.char for s in steps if s.op == "write"} - WRITABLE
    assert not bad, f"plan writes to forbidden characteristics: {bad}"
    return steps


def print_plan(steps, verbose):
    chunks = 0
    for s in steps:
        if s.op == "write" and s.char == "e0002" and not verbose:
            chunks += 1
            continue
        if chunks:
            print(f"   ... {chunks} chunks to e0002")
            chunks = 0
        wait = f"(+{s.delay_ms} ms) " if s.delay_ms else ""
        if s.op == "write":
            print(f">> {s.char} {wait}{s.data.hex(' ')}  # {s.note}")
        elif s.op == "read":
            print(f"<< {s.char} {wait}read, expect {s.expect}  # {s.note}")
        else:
            print(f"   {s.char} {s.note}")
    if chunks:
        print(f"   ... {chunks} chunks to e0002")


# --- Sending ----------------------------------------------------------------

async def send(steps, is_gif, slots_needed, scan_seconds=20):
    from bleak import BleakClient, BleakScanner  # only when really sending

    print(f"Searching for the button (up to {scan_seconds:g} seconds)...", flush=True)
    seen = {}

    def on_seen(d, adv):
        seen[d.address] = (d.name or adv.local_name or "", adv.rssi)

    async with BleakScanner(detection_callback=on_seen) as scanner:
        device = None
        for _ in range(max(1, round(scan_seconds * 2))):
            await asyncio.sleep(0.5)
            device = next((d for d in scanner.discovered_devices
                           if (seen.get(d.address, ("",))[0]).upper().startswith("BEAM")), None)
            if device:
                break
    if device is None:
        print("No BEAM button found. Nothing was sent. Devices seen, strongest first:")
        for addr, (name, rssi) in sorted(seen.items(), key=lambda kv: -kv[1][1])[:15]:
            print(f"  {rssi:4} dBm  {name or '(no name)'}  {addr}")
        sys.exit("Wake the button, check that no phone app is connected to it, and retry.")
    print(f"Connected to {device.name}")

    # The button answers each control message with a notification on e0001:
    # 00 for OK, anything else for an error (07 seemed to mean "no free slot").
    errors = []
    got_reply = asyncio.Event()

    def on_notify(_, data):
        data = bytes(data)
        stamp = datetime.now().strftime("%H:%M:%S.%f")[:-3]
        print(f"{stamp} e0001 notify: {data.hex(' ')}")
        if data and data[0] != 0:
            errors.append(data)
        got_reply.set()

    async with BleakClient(device, timeout=20) as client:
        async def read(name):
            return bytes(await client.read_gatt_char(CHARS[name]))

        free = (await read("a0006"))[0]
        print(f"Free slots: {free}; this upload needs {slots_needed}.")
        if free < slots_needed:
            sys.exit("Not enough free slots. Nothing was written.")
        if is_gif:
            # With a clip count of 0 or less, the firmware writes the new clip
            # to entry 0 without checking that it's empty. Deletes can make the
            # count too low. It's a signed byte: fe means -2.
            clips = int.from_bytes(await read("d0001"), "little", signed=True)
            print(f"Clip count: {clips}.")
            if clips <= 0:
                sys.exit(f"The button's clip count is {clips}, so a new clip could replace "
                         "a stored one. Nothing was written.")
        seg = int.from_bytes(await read("e0003"), "little")
        if seg != EXPECTED_SEGMENT_SIZE:
            sys.exit(f"Segment size is {seg}, not {EXPECTED_SEGMENT_SIZE}. "
                     f"Rerun with --segment-size {seg}. Nothing was written.")

        print("Values before writing, to restore if needed:")
        for name in ["a0001", "a0007"] + (["d0003", "d0005"] if is_gif else []):
            print(f"  {name}: {(await read(name)).hex(' ')}")

        start = time.time()
        for n, s in enumerate(steps):
            if s.delay_ms:
                await asyncio.sleep(s.delay_ms / 1000)
            if s.op == "notify":
                await client.start_notify(CHARS[s.char], on_notify)
            elif s.op == "read":
                value = int.from_bytes(await read(s.char), "little")
                if value != s.expect:
                    sys.exit(f"Step {n}: {s.char} read {value}, expected {s.expect}. "
                             "Stopping mid-transfer.")
            else:
                no_response = s.char == "e0002"
                got_reply.clear()
                await client.write_gatt_char(CHARS[s.char], s.data, response=not no_response)
                if s.char != "e0002":
                    print(f">> {s.char} {s.data.hex(' ')}  # {s.note}")
                if s.char == "e0001":
                    # Give the reply a moment to arrive. Some messages get none.
                    try:
                        await asyncio.wait_for(got_reply.wait(), 0.5)
                    except asyncio.TimeoutError:
                        pass
                if errors:
                    sys.exit(f"The button answered {errors[0].hex(' ')} (an error). "
                             f"Stopped after step {n}: {s.note}. The content may be "
                             "partly stored; check with factory menu option 15.")
        print(f"Done in {time.time() - start:.1f} s.")
        await asyncio.sleep(1)  # let any last notifications arrive


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("image", help="any image Pillow can open; a multi-frame GIF uploads as a clip")
    parser.add_argument("--id", type=lambda v: int(v, 0),
                        help="content ID (default: random 32-bit value)")
    parser.add_argument("--segment-size", type=int, default=EXPECTED_SEGMENT_SIZE)
    parser.add_argument("--jpeg", help="save the (first) encoded JPEG here, to inspect it")
    parser.add_argument("--verbose", action="store_true", help="print every chunk")
    parser.add_argument("--raw", action="store_true",
                        help="send a JPEG file's bytes unchanged: no resize, rotation, "
                             "or re-encoding (for testing what the decoder accepts)")
    parser.add_argument("--send", action="store_true",
                        help="really upload over Bluetooth (default: print the plan only)")
    parser.add_argument("--scan", type=float, default=20, metavar="SECONDS",
                        help="how long to search for the button (default 20)")
    args = parser.parse_args()

    if args.raw:
        with open(args.image, "rb") as f:
            data = f.read()
        if not data.startswith(b"\xff\xd8"):
            sys.exit("--raw needs a JPEG file.")
        is_gif, frames = False, [(data, 0)]
    else:
        is_gif, frames = load_frames(args.image)
    # Random IDs stay far above the official app's server IDs (around 0x026d1a).
    content_id = args.id if args.id is not None else secrets.randbits(31) | 0x80000000
    if not 0 < content_id < 2**64 - 1:
        sys.exit("Content ID must be between 1 and 2^64 - 2.")
    if args.jpeg:
        with open(args.jpeg, "wb") as f:
            f.write(frames[0][0])

    steps = build_plan(is_gif, frames, content_id, args.segment_size, int(time.time()))
    kind = f"GIF, {len(frames)} frames" if is_gif else "single image"
    sizes = ", ".join(str(len(j)) for j, _ in frames)
    print(f"{args.image}: {kind}; JPEG bytes: {sizes}")
    print(f"Content ID: {content_id} (0x{content_id:x})")
    print_plan(steps, args.verbose)

    if not args.send:
        print("\nPrint-only. Nothing was sent. Add --send to upload.")
        return
    asyncio.run(send(steps, is_gif, len(frames), args.scan))


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nInterrupted. The button may be left mid-transfer. "
              "What it does with a partial upload is unknown.")
