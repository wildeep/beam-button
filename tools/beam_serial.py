#!/usr/bin/env python3
"""Talk to the BEAM button's USB serial port ("STM32 Virtual ComPort").

The button's STM32F469 appears on macOS as /dev/cu.usbmodem<something> when
it's connected with a data cable.

Usage:
    python3 tools/beam_serial.py ports                 # list candidate ports
    python3 tools/beam_serial.py listen                # print anything it sends
    python3 tools/beam_serial.py send "help"           # send a line, show reply
    python3 tools/beam_serial.py send --hex "01 02"    # send raw bytes

Every session is also appended to serial_log.txt in the current folder.
Start with `listen`: it sends nothing, so it can't change the button.
"""

import argparse
import glob
import sys
import time
from datetime import datetime
from pathlib import Path

import serial  # pyserial

LOG = Path.cwd() / "serial_log.txt"


def log(direction: str, data: bytes):
    stamp = datetime.now().strftime("%H:%M:%S.%f")[:-3]
    text = "".join(chr(b) if 32 <= b < 127 else "." for b in data)
    line = f"{stamp} {direction} hex: {data.hex(' ')}\n{' ' * 13}text: {text!r}"
    print(line)
    with LOG.open("a") as f:
        f.write(line + "\n")


def find_port(explicit):
    if explicit:
        return explicit
    ports = sorted(glob.glob("/dev/cu.usbmodem*"))
    if not ports:
        sys.exit("No /dev/cu.usbmodem* port found. Check the cable carries data.")
    if len(ports) > 1:
        sys.exit(f"Several ports found, pick one with --port: {', '.join(ports)}")
    return ports[0]


def read_for(port, seconds):
    end = time.time() + seconds
    got = False
    while time.time() < end:
        data = port.read(4096)
        if data:
            log("<<", data)
            got = True
    return got


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", help="serial device, for example /dev/cu.usbmodem1234")
    parser.add_argument("--baud", type=int, default=115200,
                        help="ignored by most USB serial devices; default 115200")
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("ports")
    p_listen = sub.add_parser("listen")
    p_listen.add_argument("--seconds", type=float, default=0,
                          help="stop after this many seconds (0 = until Ctrl+C)")
    p_send = sub.add_parser("send")
    p_send.add_argument("data")
    p_send.add_argument("--hex", action="store_true", help="data is hex bytes")
    p_send.add_argument("--ending", default="\r\n",
                        help="line ending for text; default CR LF. Use '' for none")
    p_send.add_argument("--wait", type=float, default=3, help="seconds to wait for a reply")
    args = parser.parse_args()

    if args.cmd == "ports":
        for p in sorted(glob.glob("/dev/cu.*")):
            print(p)
        return

    name = find_port(args.port)
    print(f"Opening {name}. Logging to {LOG}.")
    with LOG.open("a") as f:
        f.write(f"--- {datetime.now():%Y-%m-%d %H:%M:%S} {args.cmd} on {name} ---\n")
    with serial.Serial(name, args.baud, timeout=0.2) as port:
        if args.cmd == "listen":
            print("Listening. Press Ctrl+C to stop.")
            if args.seconds:
                if not read_for(port, args.seconds):
                    print("Nothing received.")
                    with LOG.open("a") as f:
                        f.write("(nothing received)\n")
            else:
                while True:
                    read_for(port, 1)
        elif args.cmd == "send":
            payload = (bytes.fromhex(args.data) if args.hex
                       else (args.data + args.ending.encode().decode("unicode_escape")).encode())
            port.reset_input_buffer()
            port.write(payload)
            log(">>", payload)
            if not read_for(port, args.wait):
                print("No reply.")
                with LOG.open("a") as f:
                    f.write("(no reply)\n")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
