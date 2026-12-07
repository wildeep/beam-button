#!/usr/bin/env python3
"""Upload an image, GIF, or slideshow to a BEAM button over USB, without Bluetooth.

Uses Transfer (command 30) from the desktop app's packet protocol. See "USB
transfer" in docs/protocol.md. By default it only prints the plan and doesn't
open the port. Nothing is sent unless you pass --send.

With --send, it first clears any unfinished transfer, reads the content lists
and the free slots, and stops before the upload if the ID is already listed or
there's no room. Then it sends each picture as a header and 52-byte parts, and
waits while the button stores it. A GIF starts with a clip header and ends
with Activate, so the clip plays. Last, it reads the list again to check the
result.

With --slides, it creates a slideshow from content that's already stored, and
the button shows it. It stops before the upload if a slide isn't stored or the
slideshow ID is in use. Afterward it reads the slides back with command 4.

It can send only these commands: 0 (poll for a result), 1 to 3 (list images,
GIF clips, and slideshows), 4 (list a slideshow's slides), 5 (next part or
upload data), 8 (activate), 11 (free slots), and 30 (transfer).

During an upload, don't press the button's buttons, unplug it, or upload over
Bluetooth: both uploads use the same memory.

Examples:
    python3 tools/beam_usb_upload.py photo.png --id 0x7e570040          # plan
    python3 tools/beam_usb_upload.py photo.png --id 0x7e570040 --send   # upload
    python3 tools/beam_usb_upload.py anim.gif --id 0x7e570041           # GIF plan
    python3 tools/beam_usb_upload.py --slides 0x269a4 0x26d11 --interval 5 --id 0x7e570042
"""

import argparse
import secrets
import sys
import time

from beam_upload import le, load_frames, stm32_crc32
from beam_usb import BUSY, MARKER, MORE, NEXT_PART, OK, Button

POLL, SLIDES, ACTIVATE, TRANSFER = 0, 4, 8, 30
TYPE_IMAGE, TYPE_SLIDESHOW, TYPE_GIF = 1, 2, 3
INVALID = 2
PART = 52                  # most data bytes in one packet
# The receive buffer holds 480,000 bytes and the firmware doesn't check the
# size, so stay far below that. A 400x400 JPEG is normally under 60 KB.
MAX_JPEG = 200_000
ORPHANED_SLOTS = 35        # counted as free by the button, but not usable
INTERVALS = (5, 10, 20, 30, 60, 300, 1200, 3600)  # seconds; the firmware refuses others
MAX_SLIDES = 28            # deleting a slideshow clears only its first 28 positions
STATUS = {1: "the content ID already exists", 2: "invalid packet or state",
          3: "bad checksum", 4: "couldn't decode or store the content", 6: "no free slot"}


def packet(code: int, data: bytes = b"") -> bytes:
    if code not in (POLL, SLIDES, NEXT_PART, ACTIVATE, TRANSFER):
        raise ValueError(f"command {code} isn't allowed here")
    if len(data) > PART:
        raise ValueError("too much data for one packet")
    head = bytes([MARKER, code, 0, len(data) + 4]) + data
    return head + stm32_crc32(head).to_bytes(4, "little")


def build_file(jpeg: bytes, content_id: int, duration_ms=None):
    """Return (header packet, [data packets]) for an image or one GIF frame."""
    if not jpeg.startswith(b"\xff\xd8") or not 0 < len(jpeg) < MAX_JPEG:
        raise ValueError(f"need a JPEG smaller than {MAX_JPEG} bytes")
    extra = b""
    if duration_ms is not None:
        # clear_transfer() ends an unfinished frame by sending too much data.
        # It must never hit the frame's exact size, so avoid multiples of PART.
        # Decoders ignore bytes after the end of a JPEG.
        if len(jpeg) % PART == 0:
            jpeg += b"\0"
        extra = le(min(max(duration_ms // 10, 1), 0xFFFF), 2)  # units of 10 ms
    header = packet(TRANSFER, le(content_id, 8) + le(len(jpeg), 4) + bytes([TYPE_IMAGE]) + extra)
    return header, [packet(NEXT_PART, jpeg[i:i + PART]) for i in range(0, len(jpeg), PART)]


def build_clip_header(count: int, content_id: int) -> bytes:
    if not 2 <= count <= 24:
        raise ValueError("a GIF clip needs 2 to 24 frames")
    return packet(TRANSFER, le(content_id, 8) + le(count, 4) + bytes([TYPE_GIF]))


def build_slideshow(slides, interval: int, content_id: int):
    """Return (header packet, [data packets]) for a slideshow of stored content."""
    if not 1 <= len(slides) <= MAX_SLIDES or len(set(slides)) != len(slides):
        raise ValueError(f"a slideshow needs 1 to {MAX_SLIDES} different slides")
    if len(slides) * 8 % PART == 0:
        # clear_transfer() could complete a list of this length by accident.
        raise ValueError("use a slide count that isn't a multiple of 13")
    if interval not in INTERVALS:
        raise ValueError(f"the interval must be one of {', '.join(map(str, INTERVALS))}")
    header = packet(TRANSFER, le(content_id, 8) + le(len(slides), 2) + le(interval, 2)
                    + bytes([TYPE_SLIDESHOW]))
    data = b"".join(le(s, 8) for s in slides)
    return header, [packet(NEXT_PART, data[i:i + PART]) for i in range(0, len(data), PART)]


def describe(status):
    return f"status {status} ({STATUS.get(status, 'unknown')})"


def wait_reply(button, seconds):
    """Poll until the queued command finishes, and return its (status, data).

    Command 0 has no effect of its own: the button only answers it.
    """
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        time.sleep(0.1)
        # One long wait, not repeated polls: the button might answer late
        # while it erases or writes flash.
        code, status, data = button.transact(packet(POLL), timeout=30)
        if status != BUSY:
            if code == POLL:
                raise RuntimeError("the button has no result to return")
            return status, data
    raise RuntimeError("the button stayed busy")


def wait_result(button, seconds):
    return wait_reply(button, seconds)[0]


def run(button, request, seconds):
    """Queue one packet and return the command's final status."""
    _, status, _ = button.transact(request)
    if status != BUSY:
        raise RuntimeError(f"command {request[1]} not queued: {describe(status)}")
    return wait_result(button, seconds)


def clear_transfer(button):
    """Return the button's transfer state to idle. Harmless if it's idle.

    An empty transfer packet resets every state except a half-received GIF
    frame or slideshow, which answers "more". Sending too much data ends that.
    """
    for _ in range(1200):  # collect any result left over from earlier
        if button.transact(packet(POLL), timeout=30)[:2] == (POLL, OK):
            break
        time.sleep(0.1)
    else:
        raise RuntimeError("the button stayed busy")
    filler = packet(NEXT_PART, bytes(PART))
    for _ in range(3):
        status = run(button, packet(TRANSFER), 60)
        if status == INVALID:
            return
        if status != MORE:
            break
        for _ in range(MAX_JPEG // PART + 2):
            _, status, _ = button.transact(filler)
            if status != MORE:
                break
        if status == BUSY:
            wait_result(button, 120)
    raise RuntimeError("couldn't clear an unfinished transfer")


def read_ids(button, code):
    data = button.read(code)
    return [int.from_bytes(data[i:i + 8], "little") for i in range(0, len(data), 8)]


def read_slides(button, slideshow_id):
    """Return the slideshow's slide IDs, or an empty list if it isn't stored."""
    slides, code = [], SLIDES
    for _ in range(112 // 6 + 1):
        # Every part needs the ID again: the button reads it from the packet.
        _, status, _ = button.transact(packet(code, le(slideshow_id, 8)))
        if status != BUSY:
            raise RuntimeError(f"command {code} not queued: {describe(status)}")
        status, data = wait_reply(button, 30)
        slides += [int.from_bytes(data[i:i + 8], "little") for i in range(0, len(data), 8)]
        if status == OK:
            return slides
        if status != MORE:
            break
        code = NEXT_PART
    raise RuntimeError(f"couldn't read the slides: {describe(status)}")


def send_file(button, header, parts, last_status):
    """Send one image or frame. last_status is the expected final status."""
    start = time.monotonic()
    status = run(button, header, 60)
    if status != MORE:
        raise RuntimeError(f"header refused: {describe(status)}")
    ready = time.monotonic()
    for n, part in enumerate(parts):
        # Never resend a part: the button would append it twice.
        _, status, _ = button.transact(part)
        expected = BUSY if n == len(parts) - 1 else MORE
        if status != expected:
            raise RuntimeError(f"part {n + 1} of {len(parts)}: {describe(status)}")
    sent = time.monotonic()
    status = wait_result(button, 120)
    if status != last_status:
        raise RuntimeError(f"the button didn't store the content: {describe(status)}")
    print(f"  header {ready - start:.1f} s, {len(parts)} parts {sent - ready:.1f} s, "
          f"stored {time.monotonic() - sent:.1f} s")


def upload(button, clip_header, files, content_id):
    """Upload one image, or a GIF clip if clip_header is given."""
    clear_transfer(button)
    ids, free = read_ids(button, 1), button.read(11)[0]
    print(f"Before: {len(ids)} images and frames, {free} free slots.")
    if content_id in ids:
        raise RuntimeError("that content ID is already stored. Nothing was uploaded")
    if free - ORPHANED_SLOTS < len(files):
        raise RuntimeError("not enough usable free slots. Nothing was uploaded")
    if clip_header:
        # With a clip count of 0 or less, the firmware writes the new clip to
        # entry 0 without checking that it's empty.
        clips = read_ids(button, 2)
        if not clips:
            raise RuntimeError("the button's clip count is 0, so a new clip could replace "
                               "a stored one. Nothing was uploaded")
        if content_id in clips:
            raise RuntimeError("that clip ID is already stored. Nothing was uploaded")

    start = time.monotonic()
    try:
        if clip_header:
            status = run(button, clip_header, 60)
            if status != MORE:
                raise RuntimeError(f"clip header refused: {describe(status)}")
        for n, (header, parts) in enumerate(files):
            print(f"Picture {n + 1} of {len(files)}:")
            send_file(button, header, parts, OK if n == len(files) - 1 else MORE)
    except (RuntimeError, KeyboardInterrupt):
        print("The upload failed. Clearing the button's transfer state...")
        time.sleep(0.5)  # let a late reply arrive, so it isn't mistaken for a new one
        clear_transfer(button)
        if clip_header:
            print(f"Part of clip 0x{content_id:x} might be stored. Check factory menu option 15.")
        raise
    print(f"Stored. Upload time {time.monotonic() - start:.1f} s.")

    if clip_header:
        status = run(button, packet(ACTIVATE, le(content_id, 8)), 30)
        if status != OK:
            raise RuntimeError(f"the clip is stored, but didn't activate: {describe(status)}")
        print("Activated the clip.")

    ids_after, free_after = read_ids(button, 1), button.read(11)[0]
    print(f"After: {len(ids_after)} images and frames, {free_after} free slots.")
    if (sorted(ids_after) != sorted(ids + [content_id] * len(files))
            or free_after != free - len(files)):
        raise RuntimeError("the list or free slots don't match the upload. "
                           "Check factory menu option 15")
    print(f"The new ID is listed, all earlier content is still listed, "
          f"and {len(files)} slot(s) were used.")


def upload_slideshow(button, header, parts, slides, content_id):
    """Create a slideshow from stored content. The button then shows it."""
    clear_transfer(button)
    ids, free, shows = read_ids(button, 1), button.read(11)[0], read_ids(button, 3)
    print(f"Before: {len(ids)} images and frames, {free} free slots, "
          f"{len(shows)} slideshow entries.")
    missing = [f"0x{s:x}" for s in slides if s not in ids]
    if missing:
        raise RuntimeError(f"not stored on the button: {', '.join(missing)}. Nothing was uploaded")
    # Command 3 can miss a slideshow, but command 4 searches every entry.
    if content_id in ids + shows + read_ids(button, 2) or read_slides(button, content_id):
        raise RuntimeError("that content ID is already stored. Nothing was uploaded")

    try:
        send_file(button, header, parts, OK)
    except (RuntimeError, KeyboardInterrupt):
        print("The upload failed. Clearing the button's transfer state...")
        time.sleep(0.5)
        clear_transfer(button)
        print(f"Part of slideshow 0x{content_id:x} might be stored. Check factory menu option 15.")
        raise

    stored, shows = read_slides(button, content_id), read_ids(button, 3)
    ids_after, free_after = read_ids(button, 1), button.read(11)[0]
    print(f"After: {len(ids_after)} images and frames, {free_after} free slots, "
          f"{len(shows)} slideshow entries.")
    print(f"Slides read back: {', '.join(f'0x{s:x}' for s in stored) or 'none'}")
    print(f"Command 3 {'lists' if content_id in shows else 'does NOT list'} the slideshow.")
    if stored != slides or ids_after != ids or free_after != free:
        raise RuntimeError("the slides, image list, or free slots aren't as expected. "
                           "Check factory menu option 15")
    print("The slides match, and the image list and free slots are unchanged.")


def send(args, action, *details):
    if not args.send:
        print("\nPrint-only. Nothing was sent. Add --send to upload.")
        return
    import serial  # pyserial; only when really sending
    from beam_serial import find_port
    with serial.Serial(find_port(args.port), 115200, timeout=0.05) as port:
        action(Button(port, args.raw), *details)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("image", nargs="?", help="any image Pillow can open; a multi-frame GIF uploads as a clip")
    to_int = lambda v: int(v, 0)  # noqa: E731
    parser.add_argument("--slides", type=to_int, nargs="+", metavar="ID",
                        help="create a slideshow of these stored images or GIF clips, in order")
    parser.add_argument("--interval", type=int, choices=INTERVALS,
                        help="seconds per slide, with --slides (default 10)")
    parser.add_argument("--id", type=to_int,
                        help="content ID, never used before (default: random 32-bit value)")
    parser.add_argument("--jpeg", help="save the (first) encoded JPEG here, to inspect it")
    parser.add_argument("--port", help="serial device, for example /dev/cu.usbmodem1234")
    parser.add_argument("--raw", action="store_true", help="also print each packet sent")
    parser.add_argument("--send", action="store_true", help="really upload (default: print the plan)")
    args = parser.parse_args()

    if bool(args.image) == bool(args.slides):
        parser.error("give either an image or --slides")
    if args.slides and args.jpeg:
        parser.error("--jpeg needs an image")
    if args.interval and not args.slides:
        parser.error("--interval needs --slides")

    content_id = args.id if args.id is not None else secrets.randbits(31) | 0x80000000
    if not 0 < content_id < 2**64 - 1:
        sys.exit("Content ID must be between 1 and 2^64 - 2.")

    if args.slides:
        interval = args.interval or 10
        header, parts = build_slideshow(args.slides, interval, content_id)
        print(f"Slideshow, {len(args.slides)} slides, {interval} s each, content ID 0x{content_id:x}")
        print("Plan:")
        print("  Clear any unfinished transfer. Check that the slides are stored and the ID is unused.")
        print(f"  Header: {header.hex(' ')}")
        for part in parts:
            print(f"  Slides: {part.hex(' ')}")
        print("  Read the slides, the lists, and the free slots again.")
        send(args, upload_slideshow, header, parts, args.slides, content_id)
        return

    is_gif, frames = load_frames(args.image)
    if args.jpeg:
        with open(args.jpeg, "wb") as f:
            f.write(frames[0][0])

    clip_header = build_clip_header(len(frames), content_id) if is_gif else None
    files = [build_file(jpeg, content_id, ms if is_gif else None) for jpeg, ms in frames]
    kind = f"GIF clip, {len(frames)} frames" if is_gif else "single image"
    print(f"{args.image}: {kind}, content ID 0x{content_id:x}")
    print("Plan:")
    print("  Clear any unfinished transfer, then read the content lists and free slots.")
    if clip_header:
        print(f"  Clip header: {clip_header.hex(' ')}")
    for n, ((header, parts), (jpeg, ms)) in enumerate(zip(files, frames)):
        print(f"  Picture {n + 1}: {len(jpeg)} JPEG bytes" + (f", {ms} ms" if is_gif else ""))
        print(f"    header: {header.hex(' ')}")
        print(f"    {len(parts)} parts, the last: {parts[-1].hex(' ')}")
    if clip_header:
        print(f"  Activate: {packet(ACTIVATE, le(content_id, 8)).hex(' ')}")
    print("  Read the image list and free slots again.")
    send(args, upload, clip_header, files, content_id)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError) as error:
        sys.exit(f"Stopped: {error}.")
    except KeyboardInterrupt:
        sys.exit("\nInterrupted. If the upload had started, the button might keep showing "
                 "its progress screen until the next finished upload or a restart.")
