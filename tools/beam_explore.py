#!/usr/bin/env python3
"""Scan for a BEAM smart button and dump every BLE service, characteristic,
and descriptor it exposes, including any readable values.

Usage:
    python3 -m venv .venv && source .venv/bin/activate
    pip install -r requirements.txt
    python3 tools/beam_explore.py              # scan, pick the device, dump it
    python3 tools/beam_explore.py --all        # list every nearby BLE device in the scan

The report prints to the screen and saves to beam_report.txt in the current folder.
Close the BEAM app (and disconnect in LightBlue) before you run this, because
the button probably accepts only one connection at a time.
"""

import argparse
import asyncio
import sys
from datetime import datetime
from pathlib import Path

from bleak import BleakClient, BleakScanner

SCAN_SECONDS = 8
# Characteristics not to read. Reading 38bb0009 made the button disconnect.
SKIP_READ = {"38bb0009-064f-4251-9929-f00f49b22d1b"}
REPORT = Path.cwd() / "beam_report.txt"
lines = []


def out(text=""):
    print(text)
    lines.append(text)


def fmt_value(data: bytes) -> str:
    hexstr = data.hex(" ")
    printable = "".join(chr(b) if 32 <= b < 127 else "." for b in data)
    return f"hex: {hexstr}\n            text: {printable!r} ({len(data)} bytes)"


async def pick_device(show_all: bool):
    out(f"Scanning for {SCAN_SECONDS} seconds...")
    found = await BleakScanner.discover(timeout=SCAN_SECONDS, return_adv=True)
    rows = []
    for address, (device, adv) in found.items():
        name = device.name or adv.local_name or ""
        if show_all or "beam" in name.lower():
            rows.append((device, adv, name))
    if not rows:
        out("No device with 'beam' in its name was found.")
        out("Run again with --all to see every nearby device.")
        return None
    rows.sort(key=lambda r: r[1].rssi, reverse=True)
    for i, (device, adv, name) in enumerate(rows):
        out(f"[{i}] {name or '(no name)'}  id={device.address}  rssi={adv.rssi}")
        if adv.service_uuids:
            out(f"     advertised services: {', '.join(adv.service_uuids)}")
        if adv.manufacturer_data:
            for company, data in adv.manufacturer_data.items():
                out(f"     manufacturer data (company 0x{company:04x}): {data.hex(' ')}")
    if len(rows) == 1:
        return rows[0][0]
    choice = input("Enter the number of the BEAM button: ").strip()
    return rows[int(choice)][0]


async def dump(device):
    out()
    out(f"Connecting to {device.name} ({device.address})...")
    async with BleakClient(device, timeout=20) as client:
        out(f"Connected. MTU: {client.mtu_size}")
        out()
        for service in client.services:
            out(f"SERVICE {service.uuid}  ({service.description})")
            for char in service.characteristics:
                props = ", ".join(char.properties)
                out(f"  CHAR {char.uuid}  handle={char.handle}")
                out(f"       description: {char.description}")
                out(f"       properties:  {props}")
                if char.uuid.lower() in SKIP_READ:
                    out("       value:  (skipped: reading it disconnects the button)")
                elif "read" in char.properties:
                    try:
                        value = await client.read_gatt_char(char)
                        out(f"       value:  {fmt_value(bytes(value))}")
                    except Exception as e:  # noqa: BLE001
                        out(f"       value:  (read failed: {e})")
                for desc in char.descriptors:
                    try:
                        dval = await client.read_gatt_descriptor(desc.handle)
                        out(f"       DESC {desc.uuid}  {fmt_value(bytes(dval))}")
                    except Exception as e:  # noqa: BLE001
                        out(f"       DESC {desc.uuid}  (read failed: {e})")
            out()


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--all", action="store_true", help="list every BLE device")
    args = parser.parse_args()

    out(f"BEAM explore report  {datetime.now():%Y-%m-%d %H:%M}")
    device = await pick_device(args.all)
    if device is None:
        return 1
    try:
        await dump(device)
    finally:
        REPORT.write_text("\n".join(lines) + "\n")
        print(f"\nSaved report to {REPORT}")
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
