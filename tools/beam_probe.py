#!/usr/bin/env python3
"""Probe BEAM button characteristics that the official app never uses.

From the 1.5.88 firmware (see "Unused characteristics" in
docs/protocol.md):

    lookup:  write a content ID (8 bytes) to b0006, read b0006. The first
             byte is the type of the flash slot holding that ID, or ff if
             no slot has it. The firmware only searches; nothing is stored.
    frames:  write a GIF clip instance (1 byte) to d0002, then for each
             frame write its index (1 byte) to d0006 and read the frame's
             content ID from d0007. Both writes only set indexes in RAM.

Neither command writes to any characteristic that deletes content.

Examples:
    python3 tools/beam_probe.py lookup 0x269ab 0x12345678
    python3 tools/beam_probe.py lookup --first-image 0x269ab
    python3 tools/beam_probe.py frames 5
"""

import argparse
import asyncio

from bleak import BleakClient

from beam_char import find_button, resolve, stamp

EMPTY = b"\xff" * 8


async def read(client, name):
    return bytes(await client.read_gatt_char(resolve(name)))


async def write(client, name, data):
    await client.write_gatt_char(resolve(name), data, response=True)


async def lookup(client, args):
    ids = list(args.ids)
    if args.first_image:
        await write(client, "b0002", b"\x00")
        first = await read(client, "b0003")
        print(f"image index 0: id {first.hex(' ')} (0x{int.from_bytes(first, 'little'):x})")
        ids.insert(0, int.from_bytes(first, "little"))
    for content_id in ids:
        await write(client, "b0006", content_id.to_bytes(8, "little"))
        value = await read(client, "b0006")
        kind = "not found" if value[:1] == b"\xff" else f"slot type 0x{value[0]:02x}"
        print(f"lookup 0x{content_id:x}: b0006 = {value.hex(' ')}  ({kind})")


async def frames(client, args):
    await write(client, "d0002", bytes([args.clip]))
    clip_id = await read(client, "d0003")
    count = await read(client, "d0005")
    print(f"clip instance {args.clip}: id {clip_id.hex(' ')}  d0005 frame count {count.hex(' ')}")
    total = count[0] if count and count[0] != 0xFF else 0
    for index in range(max(total, 1) + args.extra):
        await write(client, "d0006", bytes([index]))
        frame_id = await read(client, "d0007")
        note = "  (empty)" if frame_id == EMPTY else f"  (0x{int.from_bytes(frame_id, 'little'):x})"
        print(f"  frame {index:2}: d0007 = {frame_id.hex(' ')}{note}")


async def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--scan", type=float, default=30, metavar="SECONDS")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("lookup", help="look up content IDs with b0006")
    p.add_argument("ids", nargs="*", type=lambda v: int(v, 0))
    p.add_argument("--first-image", action="store_true",
                   help="also look up the ID at image index 0 (b0002/b0003)")
    p = sub.add_parser("frames", help="list a GIF clip's frames with d0006/d0007")
    p.add_argument("clip", type=int, help="GIF clip instance, 0-21 (as for d0002)")
    p.add_argument("--extra", type=int, default=1,
                   help="also read this many indexes past the frame count (default 1)")
    args = parser.parse_args()

    stamp("Started")
    device = await find_button(args.scan)
    async with BleakClient(device, timeout=20) as client:
        stamp(f"Connected to {device.name}")
        await (lookup if args.command == "lookup" else frames)(client, args)
    stamp("Finished")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
