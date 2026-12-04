#!/usr/bin/env python3
"""Read, write, or watch individual characteristics on a BEAM smart button.

Characteristics can be given as a full UUID or as a short name: the service
prefix letter plus the 4-hex-digit characteristic number. Prefixes:

    a = 7253xxxx-742a-4d46-b9da-685278cf4f1a   (main service)
    b = 5e82xxxx-db47-421a-99df-ce241f539bb9
    c = 38bbxxxx-064f-4251-9929-f00f49b22d1b
    d = 99cexxxx-4d11-4477-b0fc-cf126889724c
    e = 5ceexxxx-f17a-43c4-b4c6-1771fca1bc8f
    f = 4031xxxx-2a7c-466f-bda2-fa0b0efd3786

A bare 4-hex-digit name, such as 2a19, means a standard Bluetooth UUID.

Avoid reading c0009 (38bb0009). Reading it made the button disconnect.

Examples:
    python3 tools/beam_char.py read a0002
    python3 tools/beam_char.py write a0002 20          # hex bytes
    python3 tools/beam_char.py poll a0006 a0007 --every 5
    python3 tools/beam_char.py watch a0008             # print notifications
    python3 tools/beam_char.py --scan 60 read a0006    # scan up to 60 s
    python3 tools/beam_char.py --wait 11m --scan 60 read a0006

--wait delays the command, for tests that need the button left alone for a
set time. Each run prints timestamps for when it was issued, when it
started, when it found and connected to the button, and when it finished.

Writes can change the button's state. Read a value first so you can restore it.
"""

import argparse
import asyncio
import struct
import sys
import time
from datetime import datetime, timezone

from bleak import BleakClient, BleakScanner

PREFIXES = {
    "a": "7253{}-742a-4d46-b9da-685278cf4f1a",
    "b": "5e82{}-db47-421a-99df-ce241f539bb9",
    "c": "38bb{}-064f-4251-9929-f00f49b22d1b",
    "d": "99ce{}-4d11-4477-b0fc-cf126889724c",
    "e": "5cee{}-f17a-43c4-b4c6-1771fca1bc8f",
    "f": "4031{}-2a7c-466f-bda2-fa0b0efd3786",
}
STANDARD = "0000{}-0000-1000-8000-00805f9b34fb"


def resolve(name: str) -> str:
    name = name.lower()
    if len(name) == 5 and name[0] in PREFIXES:
        return PREFIXES[name[0]].format(name[1:])
    if len(name) == 4:
        return STANDARD.format(name)
    return name


def describe(data: bytes) -> str:
    parts = [f"hex: {data.hex(' ') or '(empty)'}"]
    if len(data) == 1:
        parts.append(f"u8: {data[0]}")
    elif len(data) == 2:
        parts.append(f"u16le: {struct.unpack('<H', data)[0]}")
    elif len(data) == 4:
        value = struct.unpack("<I", data)[0]
        parts.append(f"u32le: {value}")
        if 946684800 < value < 4102444800:  # 2000-01-01 to 2100-01-01
            when = datetime.fromtimestamp(value, timezone.utc)
            parts.append(f"as time: {when:%Y-%m-%d %H:%M:%S} UTC")
    elif len(data) == 8:
        parts.append(f"u32le x2: {struct.unpack('<II', data)}")
    return "  ".join(parts)


def stamp(event: str) -> None:
    print(f"[{datetime.now():%H:%M:%S}] {event}", flush=True)


def duration(text: str) -> float:
    """Parse a duration such as 90, 90s, 11m, or 1h into seconds."""
    units = {"s": 1, "m": 60, "h": 3600}
    text = text.strip().lower()
    try:
        if text and text[-1] in units:
            return float(text[:-1]) * units[text[-1]]
        return float(text)
    except ValueError:
        raise argparse.ArgumentTypeError(f"not a duration: {text!r}") from None


async def wait(seconds: float) -> None:
    until = datetime.now().timestamp() + seconds
    stamp(f"Waiting {seconds:g} s, until "
          f"{datetime.fromtimestamp(until):%H:%M:%S}. Don't touch the button.")
    while (left := until - datetime.now().timestamp()) > 0:
        await asyncio.sleep(min(left, 60))
        left = until - datetime.now().timestamp()
        if left >= 1:
            stamp(f"{left:.0f} s left")


async def find_button(seconds: float = 10):
    start = time.monotonic()
    device = await BleakScanner.find_device_by_filter(
        lambda d, adv: (d.name or adv.local_name or "").upper().startswith("BEAM"),
        timeout=seconds,
    )
    if device is None:
        stamp(f"No BEAM button found in {seconds:g} s. "
              "Close other apps connected to it and retry.")
        sys.exit(1)
    stamp(f"Found {device.name} after {time.monotonic() - start:.1f} s of scanning")
    return device


async def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--wait", type=duration, default=0, metavar="TIME",
                        help="wait this long before scanning, such as 90, 90s, or 11m")
    parser.add_argument("--scan", type=float, default=10, metavar="SECONDS",
                        help="how long to scan for the button (default 10)")
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_read = sub.add_parser("read")
    p_read.add_argument("chars", nargs="+")
    p_write = sub.add_parser("write")
    p_write.add_argument("char")
    p_write.add_argument("hex", help="bytes to write, for example 20 or 2c01")
    p_write.add_argument("--no-response", action="store_true")
    p_poll = sub.add_parser("poll")
    p_poll.add_argument("chars", nargs="+")
    p_poll.add_argument("--every", type=float, default=5)
    p_watch = sub.add_parser("watch")
    p_watch.add_argument("chars", nargs="+")
    args = parser.parse_args()

    stamp("Issued")
    try:
        if args.wait:
            await wait(args.wait)
        stamp(f"Started: scanning for up to {args.scan:g} s")
        await run(args)
    finally:
        stamp("Finished")


async def run(args):
    device = await find_button(args.scan)
    async with BleakClient(device, timeout=20) as client:
        stamp(f"Connected to {device.name}")
        if args.cmd == "read":
            for name in args.chars:
                try:
                    data = bytes(await client.read_gatt_char(resolve(name)))
                except Exception as e:  # noqa: BLE001
                    print(f"{name}: read failed: {e}")
                    if not client.is_connected:
                        sys.exit("The button disconnected.")
                    continue
                text = "".join(chr(b) if 32 <= b < 127 else "." for b in data)
                print(f"{name}: {describe(data)}  text: {text!r}")

        elif args.cmd == "write":
            uuid = resolve(args.char)
            before = bytes(await client.read_gatt_char(uuid)) if _readable(client, uuid) else None
            if before is not None:
                print(f"before: {describe(before)}")
            payload = bytes.fromhex(args.hex)
            await client.write_gatt_char(uuid, payload, response=not args.no_response)
            print(f"wrote:  {payload.hex(' ')}")
            if before is not None:
                await asyncio.sleep(0.5)
                print(f"after:  {describe(bytes(await client.read_gatt_char(uuid)))}")

        elif args.cmd == "poll":
            print("Press Ctrl+C to stop.")
            while True:
                stamp = datetime.now().strftime("%H:%M:%S")
                for name in args.chars:
                    data = bytes(await client.read_gatt_char(resolve(name)))
                    print(f"{stamp} {name}: {describe(data)}")
                await asyncio.sleep(args.every)

        elif args.cmd == "watch":
            for name in args.chars:
                def handler(_, data, name=name):
                    stamp = datetime.now().strftime("%H:%M:%S.%f")[:-3]
                    print(f"{stamp} {name} notify: {describe(bytes(data))}")
                await client.start_notify(resolve(name), handler)
            print("Watching for notifications. Press Ctrl+C to stop.")
            while True:
                await asyncio.sleep(1)


def _readable(client, uuid):
    char = client.services.get_characteristic(uuid)
    return char is not None and "read" in char.properties


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
