#!/usr/bin/env python3
"""List the images and GIF clips stored on a BEAM smart button.

For each index, the script writes the index (1 byte) to an index
characteristic and reads the content ID back:

    images:     write b0002 (BEAM_INDEX),         read b0003 (BEAM_ID_AT_INDEX)
    GIF clips:  write d0002 (GIF_INSTANCE_INDEX), read d0003 (GIF_ID)
                and d0005 (FRAME_COUNT)

From the 1.5.88 firmware: writing b0002 only sets an index in RAM, and the
firmware rejects indexes of 112 or more. The same command handles GIF
clips. Nothing is written to flash. The index characteristics are
write-only, so their earlier value can't be read and restored; the value
is lost at the next restart anyway.

An ID of ff x 8 means the index is empty. Guess: the index counts storage
slots, not images, so expect gaps.

Without --send, the script prints its plan and doesn't connect.

Examples:
    python3 tools/beam_list.py                      # print the plan only
    python3 tools/beam_list.py --send               # images and GIF clips
    python3 tools/beam_list.py --send --type images --first 0 --last 9
"""

import argparse
import asyncio
import sys

from bleak import BleakClient

from beam_char import find_button, resolve, stamp

EMPTY = b"\xff" * 8
TYPES = {
    "images": {"count": "b0001", "index": "b0002", "id": "b0003", "extra": []},
    "gifs": {"count": "d0001", "index": "d0002", "id": "d0003", "extra": ["d0005"]},
}


def plan(args, kinds):
    print("Plan (nothing is sent without --send):")
    for kind in kinds:
        t = TYPES[kind]
        reads = ", ".join([t["id"]] + t["extra"])
        print(f"  {kind}: read {t['count']}; then for index {args.first}..{args.last}: "
              f"write one byte to {t['index']}, read {reads}")


async def list_kind(client, kind, args):
    t = TYPES[kind]
    count = bytes(await client.read_gatt_char(resolve(t["count"])))
    print(f"\n{kind}: {t['count']} reports {count.hex(' ')} ({count[0] if count else '?'})")
    found = 0
    for index in range(args.first, args.last + 1):
        try:
            await client.write_gatt_char(resolve(t["index"]), bytes([index]), response=True)
            content_id = bytes(await client.read_gatt_char(resolve(t["id"])))
            extras = [bytes(await client.read_gatt_char(resolve(c))) for c in t["extra"]]
        except Exception as e:  # noqa: BLE001
            print(f"  index {index:3}: failed: {e}")
            if not client.is_connected:
                sys.exit("The button disconnected. Stopping.")
            continue
        if content_id == EMPTY:
            if args.show_empty:
                print(f"  index {index:3}: empty")
            continue
        found += 1
        number = int.from_bytes(content_id, "little")
        line = f"  index {index:3}: id {content_id.hex(' ')}  (0x{number:x})"
        for name, data in zip(t["extra"], extras):
            line += f"  {name}: {data.hex(' ')}"
        print(line)
    print(f"{kind}: {found} non-empty indexes from {args.first} to {args.last}")


async def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--send", action="store_true",
                        help="connect and run; without it, only print the plan")
    parser.add_argument("--type", choices=["images", "gifs", "all"], default="all")
    parser.add_argument("--first", type=int, default=0, help="first index (default 0)")
    parser.add_argument("--last", type=int, default=111, help="last index (default 111)")
    parser.add_argument("--show-empty", action="store_true", help="also print empty indexes")
    parser.add_argument("--scan", type=float, default=10, metavar="SECONDS",
                        help="how long to scan for the button (default 10)")
    args = parser.parse_args()
    if not 0 <= args.first <= args.last <= 255:
        parser.error("indexes must satisfy 0 <= first <= last <= 255")
    kinds = ["images", "gifs"] if args.type == "all" else [args.type]

    plan(args, kinds)
    if not args.send:
        return

    stamp("Started")
    try:
        device = await find_button(args.scan)
        async with BleakClient(device, timeout=20) as client:
            stamp(f"Connected to {device.name}")
            for kind in kinds:
                await list_kind(client, kind, args)
    finally:
        stamp("Finished")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
