#!/usr/bin/env python3
"""Test the BEAM button's SOS ("panic") feature.

Connects, turns SOS on or off with a000e, and watches f0002 for the
notification that a 9-second function hold sends. With --ack N, it answers
the first N notifications by writing 01 to f0001 (PANIC_DELIVERED): the
first answer should flash the display red and white, the second green and
white. See "SOS mode" in docs/protocol.md.

a000e and f0001 are write-only, so their earlier values can't be read. The
firmware doesn't save the SOS setting; writing 00 to a000e turns SOS off
from any state. Unless --leave-on is given, the script writes 00 to a000e
before it disconnects.

Examples:
    python3 tools/beam_sos.py --ack 0          # watch notifications only
    python3 tools/beam_sos.py --ack 2          # acknowledge twice
    python3 tools/beam_sos.py --off            # SOS off, then watch
"""

import argparse
import asyncio
import time

from bleak import BleakClient

from beam_char import find_button, resolve, stamp


async def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--ack", type=int, default=0,
                        help="answer this many notifications with a write to f0001 (default 0)")
    parser.add_argument("--ack-delay", type=float, default=1.0, metavar="SECONDS",
                        help="wait this long after a notification before answering (default 1)")
    parser.add_argument("--off", action="store_true",
                        help="turn SOS off instead of on, then watch")
    parser.add_argument("--minutes", type=float, default=3,
                        help="how long to watch (default 3)")
    parser.add_argument("--leave-on", action="store_true",
                        help="don't turn SOS off before disconnecting")
    parser.add_argument("--scan", type=float, default=30, metavar="SECONDS")
    args = parser.parse_args()

    stamp("Started")
    device = await find_button(args.scan)
    async with BleakClient(device, timeout=20) as client:
        stamp(f"Connected to {device.name}")
        flashing = bytes(await client.read_gatt_char(resolve("f0003")))
        print(f"f0003 (PANIC_FLASHING) before: {flashing.hex(' ')}")

        start = time.monotonic()
        queue: asyncio.Queue = asyncio.Queue()

        def on_notify(_, data):
            elapsed = time.monotonic() - start
            stamp(f"f0002 notify: {bytes(data).hex(' ')}  (+{elapsed:.1f} s)")
            queue.put_nowait(bytes(data))

        await client.start_notify(resolve("f0002"), on_notify)
        value = b"\x00" if args.off else b"\x01"
        await client.write_gatt_char(resolve("a000e"), value, response=True)
        stamp(f"Wrote a000e = {value.hex()} (SOS {'off' if args.off else 'on'}). "
              "Hold the function button for 9 seconds now.")

        acks = 0
        deadline = start + args.minutes * 60
        try:
            while (left := deadline - time.monotonic()) > 0:
                try:
                    await asyncio.wait_for(queue.get(), timeout=left)
                except asyncio.TimeoutError:
                    break
                if acks < args.ack:
                    await asyncio.sleep(args.ack_delay)
                    await client.write_gatt_char(resolve("f0001"), b"\x01", response=True)
                    acks += 1
                    stamp(f"Wrote f0001 = 01 (acknowledgment {acks} of {args.ack})")
                    if acks == 1 and args.ack >= 2:
                        # The second answer only counts once the red/white
                        # flash has finished, so wait it out.
                        await asyncio.sleep(5)
                        await client.write_gatt_char(resolve("f0001"), b"\x01", response=True)
                        acks += 1
                        stamp(f"Wrote f0001 = 01 (acknowledgment {acks} of {args.ack})")
        finally:
            if not args.leave_on and client.is_connected:
                await client.write_gatt_char(resolve("a000e"), b"\x00", response=True)
                stamp("Wrote a000e = 00 (SOS off)")
    stamp("Finished")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
