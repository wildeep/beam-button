#!/usr/bin/env python3
"""Create a slideshow on a BEAM button from content that's already stored.

Upload each slide first with beam_upload.py (single images or GIF clips),
then run this script with the slideshow's new ID and the slides' IDs. It
follows the official Android app's sequence (SlideShowContentUploadManager,
app version 1.8.5):

    1. Write the slideshow ID (8 bytes) to c0003. The app writes it twice.
    2. For each slide: write its position (1 byte) to c0006, then its
       content ID (8 bytes) to c0007.
    3. Write the seconds per slide (2 bytes) to c0008. Firmware 1.5.88
       accepts only 5, 10, 20, 30, 60, 300, 1200, and 3600, and ignores
       other values. The app never sends less than 10.
    4. Write the charging-screen ID (8 bytes) to c0009: one of the slides,
       or 0 for none. Don't read c0009: reading it disconnects the button.
    5. Write the current Unix time to a0007 (config ID), then the slideshow
       ID to a0001 to show it.

Without --send, the script prints its plan and doesn't connect. It doesn't
write to any characteristic that deletes content. To remove a slideshow,
write its ID to c0004; its slides stay stored as ordinary content.

A slideshow can have at most 28 slides here. The button has room for 112,
but deleting a slideshow clears only the first 28 positions.

Examples:
    python3 tools/beam_slideshow.py 0x7e570030 0x7e570020 0x7e570021
    python3 tools/beam_slideshow.py 0x7e570030 0x7e570020 0x7e570021 --interval 10 --send
"""

import argparse
import asyncio
import time

from bleak import BleakClient

from beam_char import find_button, resolve, stamp

INTERVALS = (5, 10, 20, 30, 60, 300, 1200, 3600)  # seconds; the firmware ignores others
MAX_SLIDES = 28


def le(value: int, size: int) -> bytes:
    return value.to_bytes(size, "little")


def build_plan(args):
    steps = [("c0003", le(args.id, 8), "slideshow ID"),
             ("c0003", le(args.id, 8), "slideshow ID again, as the app does")]
    for n, slide in enumerate(args.slides):
        steps.append(("c0006", le(n, 1), f"slide position {n}"))
        steps.append(("c0007", le(slide, 8), f"slide {n} content ID 0x{slide:x}"))
    steps.append(("c0008", le(args.interval, 2), f"{args.interval} s per slide"))
    steps.append(("c0009", le(args.charging, 8),
                  f"charging screen 0x{args.charging:x}" if args.charging else "no charging screen"))
    steps.append(("a0007", le(int(time.time()), 4), "config ID = current Unix time"))
    if not args.no_activate:
        steps.append(("a0001", le(args.id, 8), "activate: show the slideshow"))
    return steps


async def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    to_int = lambda v: int(v, 0)  # noqa: E731
    parser.add_argument("id", type=to_int, help="the new slideshow's content ID")
    parser.add_argument("slides", type=to_int, nargs="+",
                        help="content IDs of stored images or GIF clips, in order")
    parser.add_argument("--interval", type=int, default=10, choices=INTERVALS,
                        help="seconds per slide (default 10)")
    parser.add_argument("--charging", type=to_int, default=0,
                        help="content ID to show while charging; one of the slides, or 0 (default)")
    parser.add_argument("--no-activate", action="store_true", help="don't write a0001")
    parser.add_argument("--send", action="store_true",
                        help="connect and write; without it, only print the plan")
    parser.add_argument("--scan", type=float, default=30, metavar="SECONDS")
    args = parser.parse_args()
    if len(args.slides) > MAX_SLIDES:
        parser.error(f"give at most {MAX_SLIDES} slides")
    if args.charging and args.charging not in args.slides:
        parser.error("--charging must be one of the slides, or 0")

    steps = build_plan(args)
    print("Plan (nothing is sent without --send):")
    for char, data, note in steps:
        print(f"  >> {char} {data.hex(' ')}  # {note}")
    if not args.send:
        return

    stamp("Started")
    device = await find_button(args.scan)
    async with BleakClient(device, timeout=20) as client:
        stamp(f"Connected to {device.name}")
        before = {c: bytes(await client.read_gatt_char(resolve(c)))
                  for c in ("c0001", "c0003", "c0008", "a0001", "a0007")}
        print("Values before writing, to restore if needed:")
        for c, v in before.items():
            print(f"  {c}: {v.hex(' ')}")
        for char, data, note in steps:
            await client.write_gatt_char(resolve(char), data, response=True)
            print(f"  >> {char} {data.hex(' ')}  # {note}")
        await asyncio.sleep(0.5)
        for c in ("c0001", "c0003", "c0008", "a0001"):
            print(f"after: {c}: {bytes(await client.read_gatt_char(resolve(c))).hex(' ')}")
    stamp("Finished")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
