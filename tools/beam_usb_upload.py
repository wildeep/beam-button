#!/usr/bin/env python3
"""Upload a single image to a BEAM button over USB, without Bluetooth.

Uses Transfer (command 30) from the desktop app's packet protocol. See "USB
transfer" in docs/protocol.md. By default it only prints the plan and doesn't
open the port. Nothing is sent unless you pass --send.

With --send, it first reads the image list and the free slots, and stops
before the upload if the ID is already listed or there's no room. Then it
sends a header, the JPEG in 52-byte parts, and waits while the button stores
the image. Last, it reads the list again to check the result.

It can send only these commands: 0 (poll for a result), 1 (list images), 5
(next part or upload data), 11 (free slots), and 30 (transfer).

During an upload, don't press the button's buttons, unplug it, or upload over
Bluetooth: both uploads use the same memory.

Examples:
    python3 tools/beam_usb_upload.py photo.png --id 0x7e570040          # plan
    python3 tools/beam_usb_upload.py photo.png --id 0x7e570040 --send   # upload
"""

import argparse
import secrets
import sys
import time

from beam_upload import le, load_frames, stm32_crc32
from beam_usb import BUSY, MARKER, MORE, NEXT_PART, OK, Button

POLL, TRANSFER = 0, 30
TYPE_IMAGE = 1
PART = 52                  # most data bytes in one packet
# The receive buffer holds 480,000 bytes and the firmware doesn't check the
# size, so stay far below that. A 400x400 JPEG is normally under 60 KB.
MAX_JPEG = 200_000
ORPHANED_SLOTS = 35        # counted as free by the button, but not usable
STATUS = {1: "the content ID already exists", 2: "invalid packet or state",
          3: "bad checksum", 4: "couldn't decode or store the image", 6: "no free slot"}


def packet(code: int, data: bytes = b"") -> bytes:
    if code not in (POLL, NEXT_PART, TRANSFER):
        raise ValueError(f"command {code} isn't allowed here")
    if len(data) > PART:
        raise ValueError("too much data for one packet")
    head = bytes([MARKER, code, 0, len(data) + 4]) + data
    return head + stm32_crc32(head).to_bytes(4, "little")


def build_upload(jpeg: bytes, content_id: int):
    """Return (header packet, [data packets])."""
    if not jpeg.startswith(b"\xff\xd8") or not 0 < len(jpeg) <= MAX_JPEG:
        raise ValueError(f"need a JPEG of at most {MAX_JPEG} bytes")
    header = packet(TRANSFER, le(content_id, 8) + le(len(jpeg), 4) + bytes([TYPE_IMAGE]))
    return header, [packet(NEXT_PART, jpeg[i:i + PART]) for i in range(0, len(jpeg), PART)]


def describe(status):
    return f"status {status} ({STATUS.get(status, 'unknown')})"


def wait_result(button, seconds):
    """Poll until the queued command finishes, and return its status.

    Command 0 has no effect of its own: the button only answers it.
    """
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        time.sleep(0.1)
        # One long wait, not repeated polls: the button might answer late
        # while it erases or writes flash.
        code, status, _ = button.transact(packet(POLL), timeout=30)
        if status != BUSY:
            if code == POLL:
                raise RuntimeError("the button has no result to return")
            return status
    raise RuntimeError("the button stayed busy")


def read_state(button):
    data = button.read(1)
    ids = [int.from_bytes(data[i:i + 8], "little") for i in range(0, len(data), 8)]
    return ids, button.read(11)[0]


def upload(button, header, parts, content_id):
    ids, free = read_state(button)
    print(f"Before: {len(ids)} images and frames, {free} free slots.")
    if content_id in ids:
        raise RuntimeError("that content ID is already stored. Nothing was uploaded")
    if free <= ORPHANED_SLOTS:
        raise RuntimeError("no usable free slot. Nothing was uploaded")

    start = time.monotonic()
    _, status, _ = button.transact(header)
    if status != BUSY:
        raise RuntimeError(f"header not queued: {describe(status)}")
    status = wait_result(button, 60)
    if status != MORE:
        raise RuntimeError(f"header refused: {describe(status)}")
    print(f"Header accepted after {time.monotonic() - start:.1f} s.")

    data_start = time.monotonic()
    for n, part in enumerate(parts):
        # Never resend a part: the button would append it twice.
        _, status, _ = button.transact(part)
        expected = BUSY if n == len(parts) - 1 else MORE
        if status != expected:
            raise RuntimeError(f"part {n + 1} of {len(parts)}: {describe(status)}")
    print(f"Sent {len(parts)} parts in {time.monotonic() - data_start:.1f} s.")

    status = wait_result(button, 120)
    if status != OK:
        raise RuntimeError(f"the button didn't store the image: {describe(status)}")
    print(f"Stored. Total time {time.monotonic() - start:.1f} s.")

    ids_after, free_after = read_state(button)
    print(f"After: {len(ids_after)} images and frames, {free_after} free slots.")
    if sorted(ids_after) != sorted(ids + [content_id]) or free_after != free - 1:
        raise RuntimeError("the list or free slots don't match one new image. "
                           "Check factory menu option 15")
    print("The new ID is listed, all earlier content is still listed, and one slot was used.")


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("image", help="any still image Pillow can open")
    parser.add_argument("--id", type=lambda v: int(v, 0),
                        help="content ID, never used before (default: random 32-bit value)")
    parser.add_argument("--jpeg", help="save the encoded JPEG here, to inspect it")
    parser.add_argument("--port", help="serial device, for example /dev/cu.usbmodem1234")
    parser.add_argument("--raw", action="store_true", help="also print each packet sent")
    parser.add_argument("--send", action="store_true", help="really upload (default: print the plan)")
    args = parser.parse_args()

    is_gif, frames = load_frames(args.image)
    if is_gif:
        sys.exit("This tool uploads still images only.")
    jpeg = frames[0][0]
    content_id = args.id if args.id is not None else secrets.randbits(31) | 0x80000000
    if not 0 < content_id < 2**64 - 1:
        sys.exit("Content ID must be between 1 and 2^64 - 2.")
    if args.jpeg:
        with open(args.jpeg, "wb") as f:
            f.write(jpeg)

    header, parts = build_upload(jpeg, content_id)
    print(f"{args.image}: {len(jpeg)} JPEG bytes, content ID 0x{content_id:x}")
    print("Plan:")
    print("  1. Read the image list (1) and free slots (11).")
    print(f"  2. Header:     {header.hex(' ')}")
    print(f"  3. First part: {parts[0].hex(' ')}")
    print(f"     Last part:  {parts[-1].hex(' ')}")
    print(f"     {len(parts)} parts in all")
    print(f"  4. Poll:       {packet(POLL).hex(' ')} until the button is done")
    print("  5. Read the image list and free slots again.")
    if not args.send:
        print("\nPrint-only. Nothing was sent. Add --send to upload.")
        return

    import serial  # pyserial; only when really sending
    from beam_serial import find_port
    with serial.Serial(find_port(args.port), 115200, timeout=0.05) as port:
        upload(Button(port, args.raw), header, parts, content_id)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError) as error:
        sys.exit(f"Stopped: {error}.")
    except KeyboardInterrupt:
        sys.exit("\nInterrupted. If the upload had started, the button might keep showing "
                 "its progress screen until the next finished upload or a restart.")
