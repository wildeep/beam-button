#!/usr/bin/env python3
"""Read the BEAM button's content lists, settings, and status over USB.

Uses the desktop app's packet protocol (see "Desktop app USB packets" in
docs/protocol.md). Only the read-only commands in COMMANDS can be sent. The
packet builder refuses every other code, including the ones that delete
content (7, 17), erase the button (13), or restart it, probably into DFU
mode (31). It also leaves out the commands that return private identifiers
(6, 15, 16).

The button answers a new command with "busy", runs it, and hands over the
result when the next valid packet arrives. This script sends each packet
again until it gets the result, then sends command 5 while the button
reports that more data is waiting.

The gifs and slideshows lists can be incomplete: the button stops at its
stored count, which is too low after some deletes. beam_list.py lists every
clip over Bluetooth. The log ends at its first zero byte; leftover bytes from
earlier replies follow it.

Examples:
    python3 tools/beam_usb.py                      # run every command
    python3 tools/beam_usb.py battery brightness   # run only these
    python3 tools/beam_usb.py --raw images         # also print the packets

Packets are also appended to serial_log.txt in the current folder.
"""

import argparse
import sys
import time
from datetime import datetime

import serial  # pyserial

from beam_serial import LOG, find_port
from beam_upload import stm32_crc32

MARKER = 0x07
NEXT_PART = 5
OK, MORE, BUSY = 0, 5, 7
MAX_PARTS = 50
EMPTY = 0xFFFFFFFFFFFFFFFF


def id_list(data):
    ids = [int.from_bytes(data[i:i + 8], "little") for i in range(0, len(data), 8)]
    return f"{len(ids)} entries" + "".join(
        f"\n    {n:3}: " + ("(empty)" if v == EMPTY else f"0x{v:x}") for n, v in enumerate(ids))


def number(data):
    return str(int.from_bytes(data, "little"))


def text(data):
    return repr(data.decode("ascii", "backslashreplace"))


def battery(data):
    return f"{data[0]}%, low byte of the voltage in mV 0x{data[1]:02x}"


# name: (command code, formatter). Read-only commands only.
COMMANDS = {
    "images": (1, id_list),
    "gifs": (2, id_list),
    "slideshows": (3, id_list),
    "name": (9, text),
    "version": (10, text),
    "free-slots": (11, number),
    "log": (12, text),
    "board-id": (14, text),
    "brightness": (20, number),
    "auto-adjust": (22, number),
    "dim-level": (24, number),
    "auto-dim": (26, number),
    "auto-off": (28, number),
    "battery": (32, battery),
}
ALLOWED = {code for code, _ in COMMANDS.values()} | {NEXT_PART}


def build_packet(code: int) -> bytes:
    if code not in ALLOWED:
        raise ValueError(f"command {code} isn't on the read-only list")
    head = bytes([MARKER, code, 0, 4])
    return head + stm32_crc32(head).to_bytes(4, "little")


class Button:
    def __init__(self, port, raw=False):
        self.port = port
        self.raw = raw

    def log(self, direction, data):
        line = f"{datetime.now():%H:%M:%S.%f}"[:-3] + f" {direction} hex: {data.hex(' ')}"
        if self.raw:
            print(line)
        with LOG.open("a") as f:
            f.write(line + "\n")

    def exchange(self, code):
        """Send a read-only command and return its reply."""
        return self.transact(build_packet(code))

    def transact(self, packet, timeout=3):
        """Send one packet and return its reply as (code, status, data)."""
        code = packet[1]
        self.port.reset_input_buffer()
        self.port.write(packet)
        self.log(">>", packet)
        reply = b""
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            reply += self.port.read(self.port.in_waiting or 1)
            if len(reply) >= 4 and len(reply) >= reply[3] + 4:
                break
        self.log("<<", reply)
        if len(reply) < 8 or reply[0] != MARKER or reply[3] < 4 or len(reply) != reply[3] + 4:
            raise RuntimeError(f"unexpected reply to command {code}: {reply.hex(' ') or 'none'}")
        # The reply's CRC isn't checked: it also covers 1 to 4 padding bytes
        # that the button doesn't clear and doesn't send.
        return reply[1], reply[2], reply[4:reply[3]]

    def call(self, code):
        """Run one command and return (status, data)."""
        # Anything but "busy" here is a result left over from an earlier
        # command. Reading it clears it, so send the command again.
        for _ in range(3):
            if self.exchange(code)[1] == BUSY:
                break
        else:
            raise RuntimeError(f"the button didn't accept command {code}")
        for _ in range(50):
            time.sleep(0.05)
            reply_code, status, data = self.exchange(code)
            if status != BUSY:
                if reply_code != code:
                    raise RuntimeError(f"sent command {code}, got a reply to {reply_code}")
                return status, data
        raise RuntimeError(f"command {code} stayed busy")

    def read(self, code):
        """Run a command and collect every part of its result."""
        status, data = self.call(code)
        for _ in range(MAX_PARTS):
            if status != MORE:
                break
            status, part = self.call(NEXT_PART)
            data += part
        if status != OK:
            raise RuntimeError(f"command {code} ended with status {status}")
        return data


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("commands", nargs="*", metavar="COMMAND",
                        help=f"any of: {', '.join(COMMANDS)} (default: all)")
    parser.add_argument("--port", help="serial device, for example /dev/cu.usbmodem1234")
    parser.add_argument("--raw", action="store_true", help="also print each packet")
    args = parser.parse_args()
    unknown = [c for c in args.commands if c not in COMMANDS]
    if unknown:
        parser.error(f"unknown command: {', '.join(unknown)}")

    with serial.Serial(find_port(args.port), 115200, timeout=0.05) as port:
        button = Button(port, args.raw)
        for name in args.commands or COMMANDS:
            code, show = COMMANDS[name]
            data = button.read(code)
            print(f"{name} ({code}): {show(data)}")


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as error:
        sys.exit(f"Stopped: {error}")
