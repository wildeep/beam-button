# BEAM Smart Button BLE protocol

This page records what's known about how the BEAM Authentic Smart Button
communicates over Bluetooth Low Energy (BLE). Mark each entry as **confirmed**
(tested on hardware) or **guess** (not tested yet).

## Hardware

- **Chip:** Nordic nRF52832 (Bluetooth 5, Arm Cortex-M4F, 512 KB flash,
  64 KB RAM). Confirmed by Nordic Semiconductor's 2018 announcement.
- **Display:** 1.4-inch round AMOLED, 400×400 pixels, 24-bit color.
- **Content types:** Static images, slideshows, and animated GIFs.
- **Other hardware:** Side button (used for an SOS feature in the official
  app), ambient light sensor, battery rated for about 24 hours.

## USB

The charging port carries data. With a data cable, macOS lists the button in
System Information as **STM32 Virtual ComPort in FS Mode** at 12 Mb/s. That's
the STM32F469 application processor exposing a USB serial port (CDC ACM),
which macOS names `/dev/cu.usbmodem*`. Confirmed 2026-12-03. A charge-only
cable shows nothing.

The IDs are ST's defaults for its Virtual COM Port example code, so the
firmware probably uses ST's USB library unchanged. What the serial port
accepts is unknown. Use `tools/beam_serial.py`.

| Field | Value | Status |
| --- | --- | --- |
| USB Vendor ID | `0x0483` (STMicroelectronics) | Confirmed |
| USB Product ID | `0x5740` (ST's stock Virtual COM Port example) | Confirmed |
| USB product version | `0x0200` | Confirmed |
| Manufacturer string | `STMicroelectronics` | Confirmed |
| Serial port output on connect | TBD | |

### Factory test menu

Sending `help` followed by CR LF prints this menu. Confirmed 2026-12-03. The
button echoed the first character (`h`) before the menu, so it might read
input one character at a time.

```text
1.  Enter MAC Address
2.  Test Accelerometer
3.  Test Ambient Light Sensor
4.  Test Gas Gauge
5.  Display Static Images
6.  Show Software Version
7.  Erase User Images
8.  Transition to DFU Mode
9.  Show RSSI
10. Test Display Brightness
11. Enter DSN
12. Enter PSN
13. Set Brightness
14. Dump slot Header
15. Dump Entity Mgr
16. Dump Config
Select an option >
```

Risk of each option, judged from its name only:

| Risk | Options | Why |
| --- | --- | --- |
| Read-only (probably safe) | 2, 3, 4, 6, 9, 14, 15, 16 | Tests and dumps |
| Changes the display only | 5, 10, 13 | Shows images or sets brightness |
| **Don't use** | 1, 11, 12 | Overwrites the Bluetooth MAC address or serial numbers (DSN, PSN) |
| **Don't use** | 7 | Erases stored images |
| **Don't use yet** | 8 | Firmware-update mode; the way back out is unknown |

"Gas gauge" is the STC3115 battery fuel gauge. "Slot header" and "Entity
Mgr" probably describe how images are stored in flash.

#### How the menu reads input

The menu reads a whole line, not one keystroke at a time. Confirmed
2026-12-03:

- The button echoes each character as it arrives but doesn't act on it.
  Sending `6` with no line ending got only the echo `6`.
- A CR LF submits the buffered line. After that, the `6` above ran option 6.
- An unrecognized line, such as `x`, gets `*****Invalid Response` and the
  menu again.
- After each option, the button prints the menu again.

So sending `16` followed by CR LF selects option 16, not option 1. Always send
the option number and the line ending together, as `beam_serial.py send`
does by default. Sending digits without a line ending leaves them in the
buffer, and they'd be prepended to the next line.

The first `help` session echoed only `h`. Why the rest of `help` wasn't
echoed is unknown, and `help` might not be a real command: any
unrecognized line might print the menu.

#### Option results

| Option | Output | Status |
| --- | --- | --- |
| 6. Show Software Version | `board ID = FF2`, `Firmware version 1.5.88 -- Built on Apr 25 2019 -- at 07:54:52` | Confirmed 2026-12-03 |

## Advertising

| Field | Value | Status |
| --- | --- | --- |
| Device name | `BEAM_` plus six hex digits, for example `BEAM_9023E0` | Confirmed |
| Advertised service UUIDs | None seen in the scan | Confirmed |
| Manufacturer data | None seen in the scan | Confirmed |

## Connection

- **MTU:** 247 bytes on macOS, so each write can carry up to 244 bytes of
  data. Confirmed.
- **One connection at a time:** Close LightBlue and the BEAM app first. Guess.
- **Reading `38bb0009` disconnects the button.** The first explorer run on
  2026-12-03 lost the connection on that read, and every read after it
  failed. Both tools skip or warn about it. Confirmed once.

## GATT services and characteristics

From the first explorer run on 2026-12-03. Values are as read then. "Short
name" is the name `tools/beam_char.py` accepts. Every purpose is a **guess**
until it's tested.

Multi-byte values appear to be little-endian, because several decode to
sensible numbers that way.

### Service A: `72530000-742a-4d46-b9da-685278cf4f1a`

Probably the main control service. It holds the only fast-write
characteristic in the custom services besides `5cee0002`, and the only
notifying characteristic besides `5cee0001` and `40310002`.

| Short name | Properties | Value read | Decoded | Possible purpose |
| --- | --- | --- | --- | --- |
| a0001 | read, write | `a6 69 02 00 00 00 00 00` | 158118 | Storage used or free, in bytes |
| a0002 | read, write | `46` | 70 | Brightness, in percent |
| a0003 | read, write | `00` | 0 | Mode or flag |
| a0005 | read, write | `2c 01` | 300 | Timeout in seconds (5 minutes), such as screen off |
| a0006 | read | `26` | 38 | Not battery percent: the screen showed 100% on USB power at the time. Possibly temperature in °C |
| a0007 | read, write | `a4 e9 9f 60` | 2021-05-15 15:32:52 UTC | Clock or last time set |
| a0008 | read, notify | `00 00 00 00 19 00 00 00` | 0, 25 | Status or transfer progress |
| a0009 | write | | | Command |
| a000a | read, write | `39` | 57 | Unknown |
| a000b | read, write | `00 00` | 0 | Unknown |
| a000c | read, write | `00 00` | 0 | Unknown |
| a000e | write | | | Command |
| a000d | write, write without response | | | Bulk data, likely image chunks |

### Service B: `5e820000-db47-421a-99df-ce241f539bb9`

| Short name | Properties | Value read | Possible purpose |
| --- | --- | --- | --- |
| b0001 | read | `4a` (74) | Unknown |
| b0002 | write | | Unknown |
| b0003 | read | `ff ff ff ff ff ff ff ff` | Unset value |
| b0004 | write | | Unknown |
| b0005 | write | | Unknown |
| b0006 | read, write | `00 00 00 00 00 00 00 00` | Unknown |

### Service C: `38bb0000-064f-4251-9929-f00f49b22d1b`

| Short name | Properties | Value read | Possible purpose |
| --- | --- | --- | --- |
| c0001 | read | `fe` (254) | Unknown |
| c0002 | write | | Unknown |
| c0003 | read, write | `ff ff ff ff ff ff ff ff` | Unset value |
| c0004 | write | | Unknown |
| c0005 | read | `00` | Unknown |
| c0006 | write | | Unknown |
| c0007 | read, write | `ff ff ff ff ff ff ff ff` | Unset value |
| c0008 | read, write | `0a 00` (10) | Unknown |
| c0009 | read, write | Read failed and disconnected | Don't read |

Services B and C share a pattern: read characteristics alternate with
write-only ones, and unset values read as all `ff`. They might be settings
stores, such as the SOS contact or slideshow settings.

### Service D: `99ce0000-4d11-4477-b0fc-cf126889724c`

Values not read yet.

| Short name | Properties |
| --- | --- |
| d0001 | read |
| d0002 | write |
| d0003 | read, write |
| d0004 | write |
| d0005 | read, write |
| d0006 | write |
| d0007 | read, write |

### Service E: `5cee0000-f17a-43c4-b4c6-1771fca1bc8f`

Values not read yet. The layout (a notify-and-write control characteristic
plus a fast-write data characteristic) is typical for a file-transfer or
firmware-update channel. **Don't write to this service** until you know which
one it is, because a bad firmware write could break the button.

| Short name | Properties | Possible purpose |
| --- | --- | --- |
| e0001 | write, notify | Control and acknowledgments |
| e0002 | write without response | Bulk data |
| e0003 | read | Status or version |

### Service F: `40310000-2a7c-466f-bda2-fa0b0efd3786`

Values not read yet.

| Short name | Properties |
| --- | --- |
| f0001 | write |
| f0002 | read, notify |
| f0003 | read, write |

### Standard services

Values not read yet.

| Service | Characteristic | Short name |
| --- | --- | --- |
| Device Information (`180a`) | Manufacturer Name String | 2a29 |
| Device Information (`180a`) | Serial Number String | 2a25 |
| Device Information (`180a`) | Hardware Revision String | 2a27 |
| Device Information (`180a`) | Firmware Revision String | 2a26 |
| Battery Service (`180f`) | Battery Level | 2a19 |

## Image transfer

Unknown. The two candidates for image data are `a000d` and `e0002`, the
only characteristics that accept writes without a response. Questions to
answer:

- Which characteristic receives image data?
- Is there a command to start or end a transfer?
- What's the image format: raw RGB pixels, JPEG, GIF, or something else?
- How is data split into chunks, and does the button acknowledge each chunk?
- Does the button require a handshake or encryption before it accepts data?

## Sources

- [Nordic Semiconductor: BEAM Smart Button announcement (2018)](https://www.nordicsemi.com/Nordic-news/2018/02/BEAM-Smart-Button)
- [ABI Research teardown of the BEAM Smart Button (EP&T)](https://www.ept.ca/features/teardown-reveals-beam-smart-button-packs-it-all-in/)
- [BEAM Authentic app on the App Store](https://apps.apple.com/us/app/beam-authentic/id1213915827)
