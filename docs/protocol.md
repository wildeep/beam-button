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
| 14. Dump slot Header | Table of 128 flash slots; see [Image storage](#image-storage) | Confirmed 2026-12-03 |
| 15. Dump Entity Mgr | Image index and GIF clip list; see [Image storage](#image-storage) | Confirmed 2026-12-03 |
| 16. Dump Config | Settings, clock, identity; see [Config dump](#config-dump) | Confirmed 2026-12-03 |

All three dumps only printed text, and the button kept working afterward.

### Image storage

From options 14 and 15, run 2026-12-03.

**Slots (confirmed):** Storage is 128 slots of 512 KB (`0x80000`) each,
starting at address `0x00000000`, so 64 MB in all. That's probably an
external flash chip. Each slot header has an address, an 8-byte `uniqueID`,
a `Valid` flag, and a type:

| Slots | Type | Notes |
| --- | --- | --- |
| 0–1 | `CONFIG` | |
| 2–15 | `FACTORY` | `uniqueID` low bytes count down 112, 111, 100, 90, 80, … 10, then 110 and 0. Built-in images, purpose unknown |
| 16–124 | `IMAGE` or `IMAGE GIFCLIP` | User content |
| 125–127 | `NONE` | `Valid = 0`, `uniqueID` all `ff`: empty |

**One frame per slot (guess):** Each GIF frame takes a whole slot. A raw
400×400 frame at 24-bit color is 480,000 bytes, which fits in 512 KB, so the
button probably stores decoded raw frames rather than GIF files. If so, the
Mac app might have to decode GIFs and send raw pixels.

**Entity manager (confirmed):** The database (`dbVersion = 4`) tracks:

- **Images:** `numImages = 74`, a list of slot numbers in display order,
  and `numFreeSlots = 38`. Slots that hold old data but aren't in any list
  seem to count as free.
- **Slideshows:** Up to 56 entries. None in use (`numSlideShowEntities = -2`).
- **GIF clips:** Up to 22 entries, each with a `uniqueId`, a frame count
  (up to 24), and the slot of each frame. Seven clips are in use (index 0
  to 6), but `numGifClipEntities` reads 6, so it might count from 0.
- **Active entity:** `SFFS_GIFCLIP_TYPE`, clip 0. "SFFS" is probably the
  firmware's flash file system.

**Unique IDs (guess):** Clip IDs are little-endian counters, such as
`0x0269a6`, `0x0269a8`, and `0x026d1a`. Frames of one clip share the clip's
ID. The official app or its server probably assigned them.

### Config dump

From option 16, run 2026-12-03. The button also prints its Bluetooth MAC
address and two serial numbers, which aren't recorded here.

| Field | Value | Matching BLE characteristic |
| --- | --- | --- |
| Date and Time | `02.01.2000@17:40:21` | None. The clock was never set, or reset on power loss |
| System uptime | 178,727,791 ms (about 2 days) | |
| Display mode | `0x2` | Unknown. Possibly GIF mode |
| brightness | `0x46` (70) | a0002 (confirmed match) |
| autoAdjust | `0x0` | Possibly a0003 |
| idleSeconds | `0x12c` (300) | a0005 (confirmed match) |
| secondsTIlNextExpression | `0x1e` (30) | Unknown |
| configId | `a4 e9 9f 60` | a0007 (confirmed match) |
| dbRev | 3 | |
| panicModeState | `PANIC_MODE_IDLE_STATE` | The SOS feature |

The raw bytes "From Flash" start `03 00 02 46 00 2c 01 1e 00 39 00`: `dbRev`,
a zero byte, display mode, brightness, autoAdjust, idleSeconds (2 bytes, little-endian),
secondsTIlNextExpression (2 bytes), and then `0x39` (57), which matches
a000a. So a000a is a stored setting the dump doesn't name. The last nonzero
bytes are the configId.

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
| a0001 | read, write | `a6 69 02 00 00 00 00 00` | 158118 (`0x0269a6`) | Probably the unique ID of the content on screen. Read again later in the evening of 2026-12-03, it was `0x0269a8`, which is GIF clip 0, the active entity in the entity manager dump. The earlier value is clip 1's ID. Not storage size. Guess |
| a0002 | read, write | `46` | 70 | Brightness, in percent |
| a0003 | read, write | `00` | 0 | Mode or flag |
| a0005 | read, write | `2c 01` | 300 | Timeout in seconds (5 minutes), such as screen off |
| a0006 | read | `26` | 38 | Not battery percent: the screen showed 100% on USB power at the time. Possibly temperature in °C |
| a0007 | read, write | `a4 e9 9f 60` | 2021-05-15 15:32:52 UTC | `configId` from the config dump (confirmed match). Probably the time settings were last saved |
| a0008 | read, notify | `00 00 00 00 19 00 00 00` | 0, 25 | Status or transfer progress |
| a0009 | write | | | Command |
| a000a | read, write | `39` | 57 | Stored config setting after secondsTIlNextExpression, unnamed in the dump (confirmed match) |
| a000b | read, write | `00 00` | 0 | Unknown |
| a000c | read, write | `00 00` | 0 | Unknown |
| a000e | write | | | Command |
| a000d | write, write without response | | | Bulk data, likely image chunks |

### Service B: `5e820000-db47-421a-99df-ce241f539bb9`

| Short name | Properties | Value read | Possible purpose |
| --- | --- | --- | --- |
| b0001 | read | `4a` (74) | Number of images: matches `numImages = 74` in the entity manager dump |
| b0002 | write | | Unknown |
| b0003 | read | `ff ff ff ff ff ff ff ff` | Unset value |
| b0004 | write | | Unknown |
| b0005 | write | | Unknown |
| b0006 | read, write | `00 00 00 00 00 00 00 00` | Unknown |

### Service C: `38bb0000-064f-4251-9929-f00f49b22d1b`

| Short name | Properties | Value read | Possible purpose |
| --- | --- | --- | --- |
| c0001 | read | `fe` (254, or -2 as a signed byte) | Number of slideshows: matches `numSlideShowEntities = -2` in the entity manager dump |
| c0002 | write | | Unknown |
| c0003 | read, write | `ff ff ff ff ff ff ff ff` | Unset value |
| c0004 | write | | Unknown |
| c0005 | read | `00` | Unknown |
| c0006 | write | | Unknown |
| c0007 | read, write | `ff ff ff ff ff ff ff ff` | Unset value |
| c0008 | read, write | `0a 00` (10) | Unknown |
| c0009 | read, write | Read failed and disconnected | Don't read |

Services B, C, and D share a pattern: read characteristics alternate with
write-only ones, and unset values read as all `ff`. Their first
characteristics match counts in the factory menu's entity manager dump
(option 15), so each service probably manages one kind of content:

| Service | Content | Evidence |
| --- | --- | --- |
| B (`5e82…`) | Images | b0001 = 74 = `numImages` |
| C (`38bb…`) | Slideshows | c0001 = -2 = `numSlideShowEntities` |
| D (`99ce…`) | GIF clips | d0001 = 6 = `numGifClipEntities`; d0003 and d0005 match clip 6 |

The value matches are confirmed (read 2026-12-03). What each service does
with them is a guess. The write-only characteristics might be commands, such
as create, select, or delete. Don't write to them until you know which.

### Service D: `99ce0000-4d11-4477-b0fc-cf126889724c`

Probably GIF clips. Values read 2026-12-03.

| Short name | Properties | Value read | Possible purpose |
| --- | --- | --- | --- |
| d0001 | read | `06` (6) | Number of GIF clips: matches `numGifClipEntities = 6` |
| d0002 | write | | Unknown. Possibly a command |
| d0003 | read, write | `1a 6d 02 00 00 00 00 00` (`0x026d1a`) | Unique ID of GIF clip 6, the working clip (`workingGifClipInstance = 6`) |
| d0004 | write | | Unknown. Possibly a command |
| d0005 | read, write | `0d` (13) | Frame count of GIF clip 6: matches its `numImages = 13` |
| d0006 | write | | Unknown. Possibly a command |
| d0007 | read, write | `ff ff ff ff ff ff ff ff` | Unset value |

### Service E: `5cee0000-f17a-43c4-b4c6-1771fca1bc8f`

The layout (a notify-and-write control characteristic
plus a fast-write data characteristic) is typical for a file-transfer or
firmware-update channel. **Don't write to this service** until you know which
one it is, because a bad firmware write could break the button.

| Short name | Properties | Possible purpose |
| --- | --- | --- |
| e0001 | write, notify | Control and acknowledgments |
| e0002 | write without response | Bulk data |
| e0003 | read | Read `00 10 00 00` (4096) on 2026-12-03. Possibly a block or buffer size in bytes |

### Service F: `40310000-2a7c-466f-bda2-fa0b0efd3786`

Values read 2026-12-03. Purpose unknown.

| Short name | Properties | Value read |
| --- | --- | --- |
| f0001 | write | |
| f0002 | read, notify | `00` |
| f0003 | read, write | `01` |

### Standard services

Values read 2026-12-03.

| Service | Characteristic | Short name | Value read |
| --- | --- | --- | --- |
| Device Information (`180a`) | Manufacturer Name String | 2a29 | `BeamAuthentic` |
| Device Information (`180a`) | Serial Number String | 2a25 | Not read. Likely a serial number |
| Device Information (`180a`) | Hardware Revision String | 2a27 | The Plant Serial Number (PSN) from the config dump, not a revision. Value not recorded |
| Device Information (`180a`) | Firmware Revision String | 2a26 | `1.5.88`: the same as the STM32 firmware version from factory menu option 6 |
| Battery Service (`180f`) | Battery Level | 2a19 | `64` (100%), on USB power |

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
