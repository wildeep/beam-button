# BEAM Smart Button BLE protocol

This page records what's known about how the BEAM Authentic Smart Button
communicates over Bluetooth Low Energy (BLE) and USB, and how its firmware
behaves. Mark each entry as **confirmed** (tested on hardware), **from the
firmware** or **from the app** (read in code, not tested), or **guess**.

## Status

What a Mac app can do with the button, as of 2026-12-06:

| Capability | Status | Details |
| --- | --- | --- |
| Find and connect over BLE | Confirmed, with a limit | The button stops advertising 6 minutes after its last connection ends or its last button press. A press of either button restarts it. See [Connection](#connection) |
| Read settings and counts | Confirmed | See [GATT services and characteristics](#gatt-services-and-characteristics) |
| Upload a single image | Confirmed | [First upload](#first-upload) |
| Upload a GIF | Confirmed | [First complete GIF upload](#first-complete-gif-upload) |
| Show content by ID (a0001) | Confirmed | Switches to any stored image or GIF clip. See [Showing content](#showing-content) |
| Delete a GIF (d0004) | Confirmed | [Deleting content](#deleting-content) |
| Delete a single image (b0004) | Confirmed | Frees the image's slot. See [Deleting content](#deleting-content) |
| Create and delete a slideshow (c service) | Confirmed | Intervals of 5, 10, 20, 30, 60, 300, 1200, or 3600 s. GIF clips work as slides. `tools/beam_slideshow.py`. See [Slideshow sequence](#slideshow-sequence) |
| List content over BLE (b0001–b0003, d0001–d0005) | Confirmed | `tools/beam_list.py`. See [Listing content](#listing-content) |
| Change settings (brightness, auto adjust, auto dim, dim level) | Confirmed | Each takes effect at once. Auto off works too, on battery only. See [Settings tests](#settings-tests) |
| Work on battery power | Confirmed | Connects, reads, and uploads an image on battery. See [Battery tests](#battery-tests) |
| Reclaim the 36 orphaned slots | No method yet | [Orphaned slots](#orphaned-slots) |
| Count usable free slots | Confirmed (2026-12-17) | a0006 includes orphaned slots. Lapel reads the slot table over USB (option 14) and counts the slots with `Valid = 0`. See [Counting usable slots](#counting-usable-slots) |
| Read settings, counts, and content IDs over USB | Confirmed | `tools/beam_usb.py`. The GIF list can be incomplete. See [Desktop app USB packets](#desktop-app-usb-packets) |
| Upload over USB (command 30) | Confirmed for images, GIF clips, and slideshows | About 5 s per image or frame, no Bluetooth needed. `tools/beam_usb_upload.py`. See [USB transfer](#usb-transfer) |
| Copy images off the button | Ruled out for firmware 1.5.88 (from the firmware) | No interface sends stored image data out. Checked 2026-12-08, including hidden menu options. See [No way to read images back](#no-way-to-read-images-back) |
| Mac app | Confirmed for listing, showing, adding and deleting images and GIFs, and brightness | The other settings aren't tested from the app on the real button. See [`app/README.md`](../app/README.md) and [Mac app design](app-design.md) |

## Progress

- **2026-12-03:** Surveyed the BLE services. Found the USB serial port and
  its factory test menu. Decompiled the official Android app and worked out
  the upload protocol and CRC. Uploaded a single image and a GIF, deleted
  GIF clips, and found the orphaned slots. Tested the power button and
  recovered a dark display. Obtained the desktop app and the 1.5.88
  firmware, and mapped the button and display power logic from the
  firmware.
- **2026-12-04:** Confirmed that the button accepts connections while the
  display is off, and that it stops advertising 6 minutes after its last
  connection or power press. Added `--scan` and `--wait` to
  `tools/beam_char.py` for timed tests.
- **2026-12-05:** Confirmed that a function press restarts advertising and
  that advertising stops by 6.5 minutes. Confirmed three firmware
  predictions about the buttons. Found in the firmware that b0002 and
  d0002 only select an index in RAM, so listing content is safe to test.
  Wrote `tools/beam_list.py` and listed all stored images and GIF clips
  over BLE; the list matched factory menu option 15. Showed older content
  by writing its ID to a0001. Uploaded a test image and deleted it with
  b0004, which freed its slot. Confirmed that button presses aren't sent
  over BLE, but polling a0001 detects function presses. Tested the SOS
  sequence end to end. Measured content limits: 112 frames, 400×400 JPEGs
  only, per-frame durations, and about 8 frames per second at most.
  Created, listed, and deleted a three-slide slideshow; a0008 notifies
  each slide change. The slide interval stayed at 10 s whatever was
  written to c0008.
- **2026-12-06:** Tested the settings over BLE: brightness, dim level and
  the double press of power, auto dim, and auto adjust from the light
  sensor all work. Found each setting's accepted values in the firmware.
  From the firmware: found why c0008 ignored the intervals tried, decoded
  the unused characteristics (a000d, b0005, b0006, c0005, d0006, d0007),
  and found that no feature uses the accelerometer. Then confirmed on
  hardware: b0006 lookups, listing a clip's frames with d0006/d0007, slide
  intervals of 20 s and 5 s (changed while the slideshow ran), GIF clips
  as slides, and accelerometer readings in four positions. Found that
  firmware 1.5.88 does handle the desktop app's USB packets, including a
  delete (7) and an erase (13); the 2026-12-05 conclusion was wrong.
  Battery tests: connected and read on battery, found that a connection
  keeps the button advertising, and tested auto off. Replugging USB
  showed no charging screen. Decoded the USB packet protocol from the
  firmware: the request checks, the busy-then-result flow, status
  codes, every command handler, and a USB upload path (command 30).
  Wrote `tools/beam_usb.py` and confirmed 14 read-only commands. The USB
  GIF list misses clips, because the button's clip count is too low.
  Checked the USB upload's failure paths in the firmware and wrote
  `tools/beam_usb_upload.py`. Uploaded the first image over USB in 4.8 s.
  Checked the GIF steps in the firmware and added GIF clips to the
  uploader, then uploaded a three-frame clip over USB in 14.1 s.
  Checked the slideshow steps in the firmware and added slideshows to the
  uploader, then created a three-slide slideshow over USB in about 0.2 s.
  It plays by itself. Uploaded an image over BLE on battery power in 8.4 s.
  Built the first version of the Mac app, Lapel, and tested it with a
  simulated button. Lapel then connected to the real button and listed
  all eight items correctly, switched the display to another GIF and
  back, and changed the brightness from 70 to 30 and back.
  It also uploaded a test image and a three-frame test GIF and deleted
  them, which freed their slots.
- **2026-12-08:** Searched the firmware for any way to read stored images
  back, and found none. Found five hidden factory menu options (20, 35, 96,
  97, and 98); 96 to 98 reset or rewrite the databases and were added to
  the safety rules.
- **2026-12-17:** Lapel now reads the slot table over USB by itself
  (factory menu option 14, read-only) whenever the button is plugged in
  with a data cable, and counts free space from the slots with `Valid = 0`.
  It matched the button: 8 usable slots, and a0006 reported 44. Found a
  36th orphaned slot, a single image `0x7e570014` in slot 57. Lapel also
  offers to send fewer frames when a clip doesn't fit.

## Open questions and planned tests

Ordered by how much each one matters for the Mac app. Run each test with
the owner's approval and record the result in the matching section.

### Capabilities to explore before app work

Added 2026-12-05: the owner wants a full picture of what the button can do
before the Mac app is designed. These come before the numbered list below.

- **A. Button presses reported to the Mac.** Answered 2026-12-05:
  ordinary presses aren't sent over BLE, but polling a0001 detects
  function presses. See
  [Button presses over BLE](#button-presses-over-ble). A panic hold
  (with a000e on) does notify f0002; see [SOS mode](#sos-mode).
- **B. SOS and display flashing (f service).** Answered 2026-12-05; see
  [SOS mode](#sos-mode). A 9-second function hold reaches the Mac, and the
  Mac can answer with two flashes. The Mac can't start the flashing on
  its own. Open: whether f0003 = `00` turns the colors off.
- **C. Content limits.** Answered 2026-12-05 from the firmware and tests;
  see [Content limits](#content-limits).
- **D. Slideshows and the charging screen.** Mostly answered 2026-12-05;
  see [Slideshow sequence](#slideshow-sequence). Creating, playing,
  listing, and deleting work. c0008
  accepts only certain intervals. Open: what the charging screen (c0009) does, and
  whether a 3-second function hold starts a slideshow.
- **E. Settings and sensors.** Answered 2026-12-06; see
  [Settings tests](#settings-tests). Brightness, dim level, auto dim,
  auto adjust, and auto off (battery only) work. Open: whether idle seconds (a0005) does anything.
- **F. Battery and charging.** Mostly answered 2026-12-06; see
  [Battery tests](#battery-tests). Open: battery life (a run of several
  hours), how accurate 2a19 is as the battery
  empties, and what makes a charging screen appear (none did on replug).
- **G. The accelerometer.** Answered 2026-12-06: it works, but no
  feature uses it. It's turned on at startup and read only by factory
  menu option 2. See [Accelerometer](#accelerometer).
- **H. The USB command set.** Reopened 2026-12-06: firmware 1.5.88 does
  handle the desktop app's USB packets, which the 2026-12-05 analysis
  missed. Decoded 2026-12-06: 30 of 32 commands have handlers, including
  reads of settings, counts, and content IDs, and Transfer (30), a full
  upload path for images, GIF clips, and slideshows over USB. Command 7
  deletes content, 13 erases the button, 17 deletes broken clips, and 31
  restarts, probably into DFU mode. Fourteen read-only
  commands are confirmed on the button. See
  [Desktop app USB packets](#desktop-app-usb-packets) and open question
  10.
- **I. Unused characteristics.** Answered 2026-12-06 from the firmware;
  see [Unused characteristics](#unused-characteristics). b0006 looks up
  a content ID in flash, c0005 counts a slideshow's slides, and d0006 and
  d0007 list a GIF clip's frames. b0005 does nothing. **a000d with `be`
  shuts the radio down**; don't write it. b0006 and d0006/d0007 confirmed
  on hardware; c0005 not yet read.

### Connection and advertising

1. **Battery life.** Unplug, note 2a19 and the time, and check every
   hour or so until the button turns off. From 2026-12-06: about 3% in
   8 minutes with a Bluetooth connection held open.
2. **Upload on battery power.** Answered 2026-12-06: a single-image upload
   works; see [Battery tests](#battery-tests). The test image is deleted.
   Not tested: a long GIF on battery.

### Content management

3. **Why a GIF slideshow stalls while a0008 notifications are on.** On
   2026-12-06, a slideshow of three GIF clips didn't advance during two
   `watch a0008` sessions (about a minute each), and a0008 sent nothing.
   Each time, slides resumed within about 10 s after the watch ended,
   and they advanced normally while a0001 was polled once a second.
   With still images (2026-12-05), a0008 notified every change. Guess:
   the GIF slide handler waits on something the notification path holds.
   Test: a GIF slideshow with no connection at all, timed by eye.
4. **What a0008 (`ACTIVE_ID`) holds.** Answered for slideshows on
   2026-12-05: it notifies the ID of each new slide. It read
   `00 00 00 00 19 00 00 00` while single images and GIF clips were shown.
5. **Setting the clock.** The config dump shows a date in 2000. Find
   whether any characteristic sets it, and whether it matters.

### Settings

6. **What auto off turns off.** On 2026-12-06 auto off turned the
    display off on battery, but the processor kept running (uptime
    unbroken). Check whether Bluetooth still advertises while it's off,
    and how much battery that state uses.
7. **Idle seconds (a0005).** From the firmware, nothing reads it except
    the code that reports it. Guess: it has no effect.

### Firmware predictions to confirm

8. **A 3-second function hold switches to a slideshow.** It did nothing on
    2026-12-05, as the firmware predicts with no slideshows stored. Retest
    with a slideshow stored (not yet done; skipped during the USB slideshow
    test on 2026-12-06).

### Storage cleanup and rescue

9. **Reclaim orphaned slots.** The only known method is factory menu
    option 7, which erases all user content (needs approval, and the
    owner's original files to upload again). The USB `CleanUp` packet
    (17) exists in firmware 1.5.88, but it runs
    `entityMgmtDropInvalGifs`, which walks the 22 clip entries and
    deletes broken clips, so guess: it doesn't free slots that belong to
    no clip. Still to check: whether any firmware path erases slots by
    their header ID.
10. **Test the USB packet commands.** Decoded 2026-12-06 from the
    firmware; see [Desktop app USB packets](#desktop-app-usb-packets).
    The read-only commands work (confirmed 2026-12-06). A single-image upload with Transfer (30)
    works, and the image shows by itself (confirmed 2026-12-06). The test
    image is deleted. A GIF clip upload and Activate (8) also work,
    and the clip plays correctly (confirmed 2026-12-06). The test clip is
    deleted. A slideshow also works and plays without an
    Activate, and command 4 lists its slides (confirmed 2026-12-06). The
    test slideshow is deleted. Still to test: the time for a larger JPEG.
    **Never send 7, 13, 17, or 31.**
13. **How `0x7e570014` was orphaned.** Found 2026-12-17 in slot 57, not
    in any list. Its ID looks like a test ID. Check the tools and logs for
    a test that used it, to see which kind of interrupted upload or delete
    leaves an orphan.
14. **Whether reading the slot table disturbs a Bluetooth connection.**
    Lapel reads it over USB after each upload while the button is plugged
    in, so the two links overlap. Not yet seen to cause trouble; watch for
    dropped connections right after an upload on USB.

### Lower priority

15. **What restarted the button after a long power hold on USB,** and which
    step of the dark-display recovery mattered. Risky to repeat.
16. **How `0xDEADBEEF` leads to DFU mode,** and how to leave DFU mode
    safely. Only needed for firmware work.

## Hardware

- **Processors:** An STM32F469 runs the firmware, the display, storage,
  and the Bluetooth software. A Nordic nRF52832 (Bluetooth 5, Arm
  Cortex-M4F, 512 KB flash, 64 KB RAM) acts only as the radio, through
  Nordic's serialization transport. The nRF52832 is confirmed by Nordic
  Semiconductor's 2018 announcement; its role is from the firmware.
- **Display:** 1.4-inch round AMOLED, 400×400 pixels, 24-bit color.
- **Content types:** Static images, slideshows, and animated GIFs.
- **Buttons:** Two, confirmed by the owner. The one at the 10 o'clock
  position is power. The one at 3 o'clock advances to the next picture. The
  official app also used a side button for its SOS feature.
- **Other hardware:** Ambient light sensor, battery rated for about 24
  hours.
- **Button controls, from BEAM's FAQ:** Hold power for 5 seconds to turn
  on or off, or 30 seconds if that doesn't work. Click power once to show the
  battery level. Click the function button (3 o'clock) once for the next
  image and twice for the previous one. Hold it for 5 seconds to switch
  between single image and slideshow mode. The FAQ gives no button for
  waking the display: dimming and turning off are timers set in the app.
  The firmware's own timings differ; see [Firmware](#firmware).

## USB

The charging port carries data. With a data cable, macOS lists the button in
System Information as **STM32 Virtual ComPort in FS Mode** at 12 Mb/s. That's
the STM32F469 application processor exposing a USB serial port (CDC ACM),
which macOS names `/dev/cu.usbmodem*`. Confirmed 2026-12-03. A charge-only
cable shows nothing.

The IDs are ST's defaults for its Virtual COM Port example code, so the
firmware probably uses ST's USB library unchanged. The serial port runs the
[factory test menu](#factory-test-menu). The desktop app's own USB commands
are a separate, undecoded set. Use `tools/beam_serial.py`.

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
| Changes the display only | 5, 10, 13 | Shows images or sets brightness. **Option 13 also accepts 222**, which over BLE is the erase command (from the firmware, 2026-12-05). Enter only 0 to 100 |
| **Don't use** | 1, 11, 12 | Overwrites the Bluetooth MAC address or serial numbers (DSN, PSN) |
| **Don't use** | 7 | Erases stored images |
| **Don't use yet** | 8 | Firmware-update mode; the way back out is unknown. Holding both buttons while the button starts on USB power does the same (from the firmware) |
| **Don't use** | 96, 97, 98 | Hidden. Reset or rewrite the databases; see [Hidden menu options](#hidden-menu-options) |

#### Hidden menu options

From the firmware, 2026-12-08. None of these is tested. The menu code also
accepts five numbers that `help` doesn't list:

| Option | What it does | Risk |
| --- | --- | --- |
| 20 | Prompts `Enter slot number:`, checks whether that flash slot is erased (`sffsIsSlotErased`), and prints `Slot N is EMPTY` or `Slot N is NOT EMPTY`. Prints no slot data | Read-only, guess |
| 35 | Toggles a flag in RAM that every log call checks. It chooses where log messages go. Guess: it turns the live debug log over USB on and off | Probably harmless; RAM only |
| 96 | Resets the factory database to defaults (`Defaulting factory database`), reads the database, waits 0.5 s, and restarts. Guess: the factory database holds the MAC address, DSN, and PSN | **Don't use** |
| 97 | Resets the settings and factory databases to defaults, prints `REMOVE USB CABLE FROM THE DEVICE`, waits 3 s, prints `THE DEVICE IS RESETTING`, and restarts | **Don't use** |
| 98 | Runs an unidentified function, and then writes the database to flash (`writeDbToFlash`), which erases and rewrites the config slot | **Don't use** |

The same code treats 9 (Show RSSI) as an invalid entry, so option 9
probably prints `*****Invalid Response`. Guess.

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
| 2. Test Accelerometer | Prints `chipId = 0x33, x = …, y = …, z = …` about three times a second until a line ending arrives, then shows the menu again. See [Accelerometer](#accelerometer) | Confirmed 2026-12-06 |
| 3. Test Ambient Light Sensor | Prints `Light sensor voltage = …` every 250 ms until a line ending arrives, then shows the menu again. Read about 0.02 V throughout, even under a flashlight, while auto adjust responded. Guess: it prints a stored value that isn't the one auto adjust reads | Confirmed 2026-12-06 |
| 4. Test Gas Gauge | Prints `ChipId = 0x14, voltage = 4191 mVdc, charge Percentage = 100% charger status = Charging` repeatedly until a line ending arrives. 0x14 is the STC3115's chip ID. Read on USB power | Confirmed 2026-12-06 |
| 6. Show Software Version | `board ID = FF2`, `Firmware version 1.5.88 -- Built on Apr 25 2019 -- at 07:54:52` | Confirmed 2026-12-03 |
| 5. Display Static Images | Echo `5`, then nothing else for about 26 seconds, then the menu again. Sends no image data over USB. The display cycles through built-in images: battery charge status, single image and slideshow icons, red, green, and blue test screens, black, and the BEAM logo | Confirmed 2026-12-03 |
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
| 2–15 | `FACTORY` | `uniqueID` low bytes count down 112, 111, 100, 90, 80, … 10, then 110 and 0. Built-in images. Probably the ones factory menu option 5 shows: battery charge status screens, mode icons, test colors, and the BEAM logo. Option 5 shows a charge-status screen for each 10% from 10% to 100% (confirmed), so slots 4–13, with IDs 100 down to 10, are probably those screens, one per level. Slots 2, 3, 14, and 15 (IDs 112, 111, 110, and 0) probably hold the other images. Guess |
| 16–124 | `IMAGE` or `IMAGE GIFCLIP` | User content |
| 125–127 | `NONE` | `Valid = 0`, `uniqueID` all `ff`: empty |

**One frame per slot (confirmed):** Each GIF frame takes a whole slot. The
app sends each frame as a JPEG file (see [Image format](#image-format)).
Whether the button stores the JPEG or decodes it first is unknown.

**Entity manager (confirmed):** The database (`dbVersion = 4`) tracks:

- **Images:** `numImages = 74`, a list of slot numbers in display order,
  and `numFreeSlots = 38`. Slots that hold old data but aren't in any list
  seem to count as free.
- **Slideshows:** Up to 56 entries. None in use (`numSlideShowEntities = -2`).
- **GIF clips:** Up to 22 entries, each with a `uniqueId`, a frame count
  (up to 24), and the slot of each frame. Seven clips are in use (index 0
  to 6), and `numGifClipEntities` reads 6: it holds the number of clips
  minus one (confirmed later; see [Deleting content](#deleting-content)).
- **Active entity:** `SFFS_GIFCLIP_TYPE`, clip 0. "SFFS" is probably the
  firmware's flash file system.

**Unique IDs (guess):** Clip IDs are little-endian counters, such as
`0x0269a6`, `0x0269a8`, and `0x026d1a`. Frames of one clip share the clip's
ID. The official app or its server probably assigned them.

### Content limits

From the firmware, 2026-12-05, unless marked otherwise:

| Limit | Value | Source |
| --- | --- | --- |
| Slot size | 512 KB | Confirmed (USB dump) |
| Slots for user content | 112 | Confirmed: with 77 frames stored and the 35 orphaned slots, uploads failed with `07` |
| Entries in the image list | 112 | Firmware: b0002 rejects 112 or more |
| GIF clips | 22 | Confirmed (USB dump) |
| Frames per GIF clip | 2 to 24 | Firmware: start transfer rejects other counts |
| Slideshows | 56 | Confirmed (USB dump) |
| Largest single image file | 520,192 bytes (under `0x7f001`) | Firmware: start transfer rejects larger files |
| Frame duration | Per frame, in units of 10 ms, up to 655 s | Confirmed: 0.2 s and 2 s frames in one clip played as set |
| Fastest playback | About 125 ms per frame (8 frames per second) | Confirmed: a 24-frame clip set to 20 ms per frame looped in about 3 s |
| Image size | 400×400 only | Confirmed: 800×800 and 200×200 JPEGs were rejected |

The button decodes each JPEG when it arrives (`decompressing all %d bytes
as JPEG`) and probably stores the decoded pixels. A 400×400 image at 3
bytes per pixel is 480,000 bytes, which fits a 512 KB slot. If so, JPEG
quality doesn't change how much content fits: every frame takes one slot,
so the button holds about 112 frames in all, shared by images and GIF
frames.

The start transfer message comes in three lengths: 14 bytes (single
image), 15 bytes (adds a frame number), and 17 bytes (adds a frame number
and a 2-byte duration). The upload tool already sends the 17-byte form
for GIF frames, with each frame's duration from the GIF.

**Test results (confirmed 2026-12-05, USB power):**

- **Per-frame durations work.** A 4-frame clip with frames of 0.2 s and
  2 s showed each frame for its own time.
- **Playback tops out at about 8 frames per second.** A 24-frame clip
  with 20 ms frames looped about every 3 seconds, so about 125 ms per
  frame. Shorter durations play at that speed. Guess: the limit is
  reading a decoded frame (480 KB) from flash.
- **Only 400×400 JPEGs are accepted.** An 800×800 and a 200×200 JPEG,
  sent unchanged with `beam_upload.py --raw`, both got `11` after the
  end transfer message. Nothing was stored: the counts didn't change. So
  `11` probably means the JPEG couldn't be decoded or had the wrong size.
- **Progressive JPEGs work.** A 400×400 progressive JPEG showed cleanly.
- **The button doesn't rotate images.** The unrotated JPEG showed upside
  down, so the sender must rotate each image 180°, as the upload tool
  does.
- **A full button answers `07`.** With every usable slot taken (77
  frames plus the 35 orphaned slots), a start transfer got `07`, which
  confirms that `07` means no usable slot. Deleting a 24-frame clip freed
  24 slots right away.
- **Deleting a clip that isn't on screen works with d0004,** and so does
  b0004 for an image. After the tests, the counts returned to 49 frames
  and 63 free slots.

Upload times: a 4-frame clip took 28 s, and a 24-frame clip 162 s, about
7 s per frame. A single image takes about 5 to 7 s.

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

### Desktop app and USB commands

BEAM's [firmware page](https://www.beamauthentic.com/firmware) offers a
desktop app that upgrades the firmware over USB. The Mac version,
`MAC-Beam-1.0.95.zip` (10,790,964 bytes, SHA-256
`cd92a26d93a1f7ab5a653bf411f956c4d19f9b48d56b63a231732e7e0a000700`), was
downloaded on 2026-12-03 and inspected without running it. Confirmed from
its contents:

- It's a Qt app with a bundled `dfu-util`, the standard USB firmware-update
  tool, called with the address `0x08004000:leave`. The first guess was a
  16 KB bootloader with the firmware at `0x08004000`. Probably wrong: the
  `.dfu` image targets `0x08000000`, and its absolute pointers match that
  address. `0x08004000:leave` might only be the address dfu-util jumps to
  when it leaves DFU mode. Guess.
- **The firmware isn't in the app.** The app downloads a `.dfu` file from
  BEAM's API (`api.beamauthentic.com`) or asks for one. On 2026-12-03 the API
  didn't respond and `business.beamauthentic.com/settings` returned 404, so
  the official way to get the firmware is gone.
- **The app has a USB command set** separate from the factory menu. See
  [Desktop app USB packets](#desktop-app-usb-packets).
- **For this button, the app uses the factory menu.** It finds options by
  matching menu text: `(\d+). Dump Config`, `(\d+). Show Software
  Version`, and `(\d+). Transition to DFU Mode`, and reads the MAC
  address, advertising name, and firmware version from the replies.

### Desktop app USB packets

Decoded 2026-12-05 from the Mac app's code (`MAC-Beam-1.0.95`, which kept
its C++ symbols), and on 2026-12-06 from the firmware. Fourteen read-only
commands are confirmed on the button; `tools/beam_usb.py` sends them and
refuses all others.

Each command is a class with a `commandCode()`. The packet
(`RPCCommand::commandPackage`) is:

| Bytes | Value |
| --- | --- |
| 1 | `07` (the RPC marker, `rpcCommandId`) |
| 1 | Command code |
| 1 | `00` |
| 1 | Length: data length + 4 |
| n | Data |
| 4 | Checksum, little-endian. The app pads the packet to a multiple of 4 and works on 32-bit words. Guess: the same STM32 CRC as BLE uploads |

Packets are at most 64 bytes; longer data goes in follow-up packets. A
reply is complete when its length equals byte 3 plus 4.

| Code | Command | Code | Command |
| --- | --- | --- | --- |
| 1 | Read images | 15 | Read device serial |
| 2 | Read GIFs | 16 | Read plant number |
| 3 | Read slideshow | 17 | Clean up (waits up to 180 s) |
| 4 | Read slideshow images | 18 | Cancel upload |
| 5 | End transfer, next part | 19 | Set charging display |
| 6 | Read MAC address | 20 | Read brightness |
| 7 | Ping, delete | 21 | Set brightness |
| 8 | Activate | 24 | Read dim level |
| 9 | Read name | 25 | Set dim level |
| 10 | Read firmware version | 30 | Transfer |
| 11 | Free slots | 31 | Open DFU |
| 12 | Read log | 32 | Read battery |
| 13 | Erase content | | |
| 14 | Read board ID | | |

"Read images" returns content IDs (`toUuidsList`), not image data, so even
where it works it wouldn't copy images off the button.

**Firmware 1.5.88 handles these packets (from the firmware,
2026-12-06).** This corrects the 2026-12-05 conclusion, which missed a
jump table. Apart from the two tests below, this section is from the
firmware.

**First packet test (confirmed 2026-12-06).** Sent Read firmware version
twice with `tools/beam_serial.py send --hex`, about 10 seconds apart:

| Sent | Reply | Meaning |
| --- | --- | --- |
| `07 0a 00 04 26 1c 0c 8f` | `07 0a 07 04 9a 67 dc d9` | Status 7, busy |
| The same packet | `07 0a 00 0a 31 2e 35 2e 38 38 a1 8d 8a 98` | Status 0, `1.5.88` |

This confirms the request format, the request CRC, and the
busy-then-result flow.

**Read-only commands (confirmed 2026-12-06).** `tools/beam_usb.py` ran 14
commands in about 2 s:

| Command | Result |
| --- | --- |
| 10, 14, 9 | `1.5.88`, `FF2`, and the device name |
| 11 | 63 free slots, as in factory option 15 |
| 20, 22, 24, 26, 28 | 70, 0, 57, 0, 0: the values last set over BLE |
| 32 | 100%, voltage low byte `5f` |
| 1 | 49 IDs, one per stored frame, in 9 parts. Same count as factory option 15. A GIF frame has its clip's ID |
| 2 | 4 entries: two clips and two empty (`ff` × 8). **Incomplete**: the button holds 5 clips |
| 3 | Empty. No slideshow is stored |
| 12 | The end of one log line, then leftover bytes |

**The GIF and slideshow lists can miss content.** Commands 2 and 3 read
entries from 0 up to the stored count, but deletes leave gaps and can make
the count too low. In the last factory option 15 dump, the clips were in
entries 0, 3, 4, 5, and 6 with `numGifClipEntities` at 4, so command 2
stopped at entry 3. Slideshows start out better: creating one while the
count is 0 or less sets the count to 1 and uses entry 0 (0x080013c6), so
command 3 should list the next slideshow (from the firmware; an earlier
guess here said it wouldn't). It can still miss one after a delete leaves a
gap. Command 4 searches all 56 entries by ID. Use BLE (`tools/beam_list.py`) for a full list of clips.

The USB receive code in the factory menu (around 0x08018398) checks each
buffer: when the first byte is `07` and the second is below 0x22, it
passes the buffer to a packet parser (0x0801b61e) instead of the menu.

#### Request format

The validation function (0x0801b1e2) checks:

- Byte 0 is `07`.
- Byte 1, the command code, is 32 or less.
- Byte 3, the length L, is below 57 (0x39). L is the data length + 4, so
  a packet carries at most 52 data bytes.
- The USB buffer is exactly L + 4 bytes: one packet per USB write.
- The checksum, in the 4 bytes after the first L bytes, matches the CRC
  of those L bytes, zero-padded to a multiple of 4. The CRC is the same
  as for BLE uploads (`stm32_crc32` in `tools/beam_upload.py`), stored
  little-endian.

Byte 2 isn't checked; the app sends `00`. A packet that fails a check
gets status 2, or status 3 for a bad checksum.

#### Replies and the busy flow

The parser doesn't run a command at once. A valid packet is copied to a
queue, and the button replies with status 7 (busy). A main-loop task
(0x0801b6d8) runs the command and stores its reply. The next valid
packet, whatever its command, gets that stored reply and is otherwise
ignored. So to run a command, send its packet, then send any valid
packet (the same one is simplest) to collect the result.

A reply has the same layout as a request, with the status in byte 2:

| Bytes | Value |
| --- | --- |
| 1 | `07` |
| 1 | Command code |
| 1 | Status |
| 1 | Length: data length + 4 |
| n | Data, at most 52 bytes |
| 4 | Checksum |

**Don't check the reply's checksum.** The reply builder (0x0801b252) adds
1 to 4 padding bytes to the CRC input, a full 4 when the length is already
a multiple of 4. It doesn't clear or send them, so they hold leftovers from
earlier replies. Confirmed 2026-12-06: two `1.5.88` replies had different
checksums, and the second matched a CRC over a leftover byte of the first
reply's checksum.

Status codes, from the handlers:

| Status | Meaning |
| --- | --- |
| 0 | Done |
| 1 | Transfer: the content ID already exists (guess) |
| 2 | Invalid: unknown command, bad packet, bad value, or not found |
| 3 | Bad checksum |
| 4 | Failed: content already exists or couldn't be stored (guess) |
| 5 | More to come: send command 5 to continue |
| 6 | No room: no free slot, or the reply buffer is too small |
| 7 | Busy: the command is queued; send another packet for the result |

**Command 5 continues the last command** that returned status 5. The
firmware remembers that command and runs it again with a continue flag.
Any other command resets it. During a transfer (30), command 5 packets
carry the content data and are handled at once, without the busy step.

#### Commands

The handlers, from the jump table at 0x0801b70a. Names in the second
column come from the app; behavior comes from the firmware.

| Code | App name | Data sent | What the firmware does | Safe to send |
| --- | --- | --- | --- | --- |
| 1 | Read images | none | Lists image and frame IDs, 6 per reply (8 bytes each). Status 5 means more; continue with command 5 | Yes (read-only) |
| 2 | Read GIFs | none | Same, for GIF clips. Can be incomplete | Yes (read-only) |
| 3 | Read slideshow | none | Same, for slideshows. Can be incomplete | Yes (read-only) |
| 4 | Read slideshow images | 8-byte ID | Same, for the slides of the slideshow with that ID. The packet must be exactly 16 bytes, and so must each command 5 packet that asks for the next part: repeat the ID in it. An unknown ID gives an empty list | Yes (read-only) |
| 5 | Next part | depends | Continues the last command; carries data during a transfer | Only as part of 1–4, 12, or 30 |
| 6 | Read MAC address | none | Returns the Bluetooth address. Private: don't record it | Yes (read-only) |
| 7 | Ping, delete | type + 8-byte ID | **Deletes content.** Data byte 0 picks the type (1 image, 2 slideshow, 3 GIF clip), bytes 1–8 are the content ID, then entity command 1 (delete). A Ping with no data would act on leftover buffer bytes | **No** |
| 8 | Activate | 8-byte ID | Shows that content, like writing a0001 (entity command 2) | Yes (changes the display only) |
| 9 | Read name | none | Returns the device name | Yes (read-only) |
| 10 | Read firmware version | none | Returns `1.5.88` (6 bytes) | Yes (read-only) |
| 11 | Free slots | none | Returns the number of free slots (1 byte) | Yes (read-only) |
| 12 | Read log | none | Reads the debug log, a 1 KB RAM ring buffer, from its oldest byte to the first zero byte. Every entry ends with a zero, so it returns at most the rest of one entry, or nothing until the buffer has wrapped. The reply is always 52 bytes, so leftover bytes follow the text | Yes (read-only) |
| 13 | Erase content | none | **Erases the button**: calls the brightness setter with `de`, the same as writing `de` to a0002 | **No** |
| 14 | Read board ID | none | Returns the board ID string | Yes (read-only) |
| 15 | Read device serial | none | Returns the DSN (16 bytes). Private | Yes (read-only) |
| 16 | Read plant number | none | Returns the PSN (16 bytes). Private | Yes (read-only) |
| 17 | Clean up | none | Runs `entityMgmtDropInvalGifs`: deletes GIF clips with missing frames | **No** (deletes) |
| 18 | Cancel upload | — | No handler: status 2 | No need |
| 19 | Set charging display | two 8-byte IDs | `entityMgmtSetChrgScreenUID`: checks that the second ID exists and that the first is a slideshow containing it, saves it as that slideshow's charging screen, then `entityMgmtShowChrgScreen` | Ask first (writes a setting) |
| 20 | Read brightness | none | Same value as a0002 | Yes (read-only) |
| 21 | Set brightness | 1 byte | Same setter as a0002, but rejects values above 100 with status 2, so `de` can't erase through it | Ask first (setting) |
| 22 / 23 | (not in the app) | none / 1 byte | Read / set auto adjust (a0003). 23 accepts only 0 or 1 | 22 yes; 23 ask first |
| 24 / 25 | Read / set dim level | none / 1 byte | Same as a000a. 25 rejects values above 100 | 24 yes; 25 ask first |
| 26 / 27 | (not in the app) | none / 1 byte | Read / set auto dim (a000b). 27 accepts only 0 or 1 and passes it as a 1-byte value to a setter that expects 2 bytes. Guess: it can only turn auto dim off, or does nothing | 26 yes; 27 ask first |
| 28 / 29 | (not in the app) | none / 1 byte | Read / set auto off (a000c). 29 has the same 0-or-1 limit as 27 | 28 yes; 29 ask first |
| 30 | Transfer | header, then data in command 5 packets | Uploads content; see [USB transfer](#usb-transfer) | Ask first (writes content) |
| 31 | Open DFU | none | Stops USB, waits, and restarts. Guess: into DFU mode, like factory option 8 | **No** |
| 32 | Read battery | none | Returns 2 bytes from the battery gauge data: the charge percentage, then the low byte of the voltage in mV | Yes (read-only) |

The list commands (1–4) call functions through a table in RAM at
0x20001814. Its starting values are in the firmware's compressed startup
data (at 0x08045add). Decompressed, the table points to functions at
0x08000e66–0x08000fc4 that only read, which confirms the content types.

#### USB transfer

Command 30 (0x0801aae8) is a second upload path, separate from the BLE
upload service. Uploading images, GIF clips, and slideshows is
confirmed. The first packet is a header:

| Bytes | Image or GIF frame | Slideshow | GIF clip |
| --- | --- | --- | --- |
| 0–7 | Content ID | Slideshow ID | Clip ID |
| 8–11 | Data size in bytes (32-bit) | Slide count (16-bit), then seconds per slide (16-bit) | Frame count, 2 to 24 (32-bit) |
| 12 | Type `01` | Type `02` | Type `03` |
| 13–14 | Frame duration in units of 10 ms (16-bit), only for frames inside a clip | — | — |

The seconds per slide must be 5, 10, 20, 30, 60, 300, 1200, or 3600, the
same set as c0008. An image header picks a free slot and erases it if
needed (status 6 if none is free, status 1 if a slot already has the ID).

After the header, the host sends the data in command 5 packets, up to 52
bytes each. The button answers status 5 until it has the declared size,
or status 2 if more arrives. At the full size it answers 7 (busy), stores
the content, and returns the result on the next packet. For a slideshow
the data is the slide IDs, 8 bytes each. For a GIF clip, each frame is
its own image header (type `01` with a frame duration) and data, and the
button returns status 5 after each frame until the last. Send every frame
header as command 30, not 5: the parser accepts data parts only when the
last queued command was 30. Each frame header must repeat the clip's ID, or
it gets status 1.

52-byte packets make a 30 KB image about 600 packets, each answered
before the next.

**Polling with command 0.** The parser answers command 0 itself and never
queues it, so it's a safe way to collect a result. While a command runs, it
gets status 7; when the result is ready, it gets the result; otherwise, it
gets status 0 with command code 0.

**What can go wrong (from the firmware, 2026-12-06):**

- **Interrupted upload:** the slot's header is written last, after the
  image data, so an unfinished upload leaves its slot free. The transfer
  state stays in RAM, so the next header gets status 2, which resets it,
  and the one after that works.
- **Interrupted GIF frame:** this case doesn't reset. If a clip upload stops
  partway through a frame's data, the next header gets status 5, as if it
  were accepted, but the new data is added to the old frame. To clear it,
  send command 5 parts until the frame's size is exceeded (status 2). To
  clear any state, send command 30 with no data: status 2 means idle, and
  status 5 means a frame or slideshow is unfinished. The uploader does this
  before each upload and after a failure. It also keeps frame sizes off
  multiples of 52, so the extra parts can't complete a frame by accident.
- **Partial clips:** the clip entry is created by the clip header, so a
  failed clip upload leaves an incomplete clip. Delete it with d0004.
- **Clip count of 0 or less:** creating a clip then writes to entry 0
  without checking that it's empty (entity command 0, also used by BLE).
  Deletes make the count too low, so after enough of them a new clip could
  replace a stored clip and orphan its frames. The USB uploader refuses a
  clip when command 2 lists nothing, and `tools/beam_upload.py` refuses one
  when d0001 is 0 or less.
- **Progress screen:** the button switches to its progress screen before it
  checks the header's ID and slot. Guess: after a refused or interrupted
  upload, the screen stays until the next finished upload or a restart. So
  check the ID and free slots first.
- **Size:** the firmware doesn't check the declared size. The receive
  buffer (0xc01d4c00) has 480,000 bytes before the decoded image's buffer.
- **Bluetooth:** BLE uploads use the same two buffers. Never run both at
  once.
- **Physical buttons:** they're blocked during a BLE upload, but not during
  a USB upload. Don't press them.
- **Checks:** unlike BLE, there's no checksum of the whole file, only one
  per packet.

After the data arrives, the code is shared with BLE uploads: the same JPEG
decoder, slot writer, and image list. The slot stores the decoded picture
(400 × 400 × 3 = 480,000 bytes), not the JPEG. Adding an image also makes
it the active content, so it shows without an Activate command. Confirmed
2026-12-06.

A GIF clip needs an Activate (8) at the end. Guess: each stored frame
becomes the active image, so without it the display stays on the last frame.

**Slideshows (from the firmware, 2026-12-06).** When the whole
list has arrived, the button (0x0801aa10) creates the slideshow, adds each
slide by its content ID, sets the interval, and shows the slideshow. So it
doesn't need an Activate (confirmed). No image data is written, and no slots are used.
Things to watch for:

- **Missing slide:** an ID that isn't stored gives status 4 and leaves a
  partial slideshow. If the first slide is the missing one, the entry has no
  slides, and c0004 skips entries with no slides, so it couldn't be deleted
  that way. Check every ID first.
- **Existing slideshow ID:** the header doesn't check for it. The button
  selects the old slideshow, then fails with status 4 at its first filled
  position. Use a new ID.
- **No more than 28 slides:** a slideshow has 112 positions, but deleting one
  (0x08001c80) clears only the first 28. Positions after that stay filled,
  so a later slideshow in the same entry would fail there. This also applies
  to slideshows created over BLE. Both slideshow tools enforce the limit.
- **Slide count of 0:** never send it. The header alone would count as a
  complete list, and the next command 30 would create an empty slideshow.
- **Interrupted list:** the state doesn't reset by itself. Sending too much
  data gives status 2 but, unlike for a frame, no reset; the next empty
  command 30 resets it. Filler parts of 52 bytes could complete a list of 13
  or 26 slides by accident.

The uploader checks the slide IDs and the slideshow ID first, and refuses
lists of 0, 13, 26, or more than 28 slides, and repeated slides.

**First USB slideshow (2026-12-06).** Created slideshow `0x7e570042` from
`0x269a4`, `0x26d11`, and `0xb36c0ae0` with a 5 s interval. Confirmed: the
header took 0.1 s and storing the list 0.1 s, with status 0. Command 4
returned the three slides in order, and command 3 went from no entries to
listing the slideshow. The 49 images and frames and the 63 free slots didn't
change. The three images loop on the display, about 5 s each (checked by
eye), without an Activate. Afterward, writing `0x269ab` to a0001 and the
slideshow's ID to c0004 over BLE removed it: c0001 read `00`, command 3
listed nothing, and the image list, free slots, and settings matched those
from before.

**Uploader:** `tools/beam_usb_upload.py` uploads a still image or a GIF
clip, or creates a slideshow of stored content with `--slides`. It only prints its plan unless given `--send`. Interrupted uploads are
tested only against a simulated button.

**First USB GIF upload (confirmed 2026-12-06).** Uploaded
`samples/count123.gif` (three frames) as clip `0x7e570041` in 14.1 s, about
4.7 s per frame: 2.5 s to prepare the slot, under 0.1 s for the data, and 2
s to store it. BLE takes about 7 s per frame. Activate returned status 0.
Afterward the button listed 52 images and frames and 60 free slots, with
all earlier IDs and the settings unchanged. The clip took entry 1, the
lowest empty one, and the clip count went from 4 to 5. The display played
all three frames in order, upright, for about one second each, which
confirms the 10 ms duration unit. Afterward, writing `0x269ab` to a0001 and
the test clip's ID to d0004 over BLE removed the clip: the image list, the
clip count (4), and the free slots (63) matched those from before.

**First USB upload (confirmed 2026-12-06).** Uploaded
`samples/usb_test.png` (11,480 JPEG bytes) with ID `0x7e570040`:

| Step | Time |
| --- | --- |
| Header, until status 5 (the button picks and prepares a slot) | 2.4 s |
| Data, 221 parts | 0.08 s, about 137 KB/s |
| Decoding and storing, until status 0 | 2.3 s |
| Total | 4.8 s |

Every reply matched the decoded flow. Afterward the button listed 50 images
and frames instead of 49, all earlier IDs were still listed, free slots went
from 63 to 62, and the settings were unchanged. The display showed the new
image, upright, without an Activate command, so USB images need the same
180-degree rotation as BLE images. Over BLE, a0001 read the new ID. Writing
the earlier ID to a0001 and the test ID to b0004 removed the image, and the
USB list matched the one from before the upload. The data takes almost no time, so a larger JPEG should
take about the same 5 s. Guess.

**Firmware files are still online.** The Internet Archive saved a listing of
`firmware.beamauthentic.com` from August 17, 2019. It lists firmware files
from `1.3.17.dfu` (September 2017) to `1.5.88-dev.dfu` (June 14, 2019), plus
desktop apps and Windows tools. On 2026-12-03 the server still served
`1.5.88-dev.dfu` (286,653 bytes, ETag `93d360607977e6c06356d7e6f0333a0b`)
and `1.5.87.dfu` (286,552 bytes). `1.5.88-dev.dfu` matches the button's
firmware: it contains the same version and build stamp (`Apr 25 2019`,
`07:54:52`) that factory option 6 prints. Confirmed 2026-12-03.

## Firmware

`1.5.88-dev.dfu` was downloaded on 2026-12-03 (SHA-256
`b54b79aec1fcee432676acd9d3e2e9477cff552897cb4f61d2955caec2b72273`). It's a
DfuSe file with one target, `BEAM-1.5.88-BATTERY`, holding one 286,344-byte
image for flash address `0x08000000`. The image isn't encrypted and keeps
its debug messages and function names. Confirmed. The file isn't in this
repository; download it from `firmware.beamauthentic.com` to repeat the
analysis.

Everything in this section comes from reading the disassembly. None of it is
tested on hardware unless it says so.

### Bluetooth stack

The STM32 runs the Bluetooth host itself: the firmware contains Nordic's
serialization code (`sd_ble_gatts_characteristic_add`,
`gap_whitelist_set_rsp_dec`, and others), so the nRF52832 is only a radio
running Nordic's connectivity firmware. Every GATT service,
characteristic, and handler is defined in the STM32 firmware.

Most characteristics use read and write authorization: the stack passes
each read or write to a firmware callback, which answers it. When a write
value is rejected, the callback still reports success over BLE, so the
write looks accepted. Read the value back to check it.

Each handler turns a BLE request into an entity-manager command. Entity
types: 4 is a slideshow, 8 is an image, 0x10 is a GIF clip. Commands seen
so far:

| Command | Meaning |
| --- | --- |
| 7 | Count: images, or frames in the working slideshow or GIF clip |
| 12 | Set the index used by command 13 |
| 13 | Get the content ID at that index |
| 15 | Look up a content ID in flash and return its slot's type |
| 0x11 | Choose the working GIF clip |
| 0x12, 0x13 | Get and set the slideshow interval |

### No way to read images back

From the firmware, 2026-12-08: firmware 1.5.88 has no way to send stored
image data off the button. Checked:

- **USB.** All 37 calls to the USB send function are in the factory menu
  or the logging code. The menu sends only fixed text, and the dumps print
  slot headers, IDs, and settings. The desktop-app packets were mapped
  earlier and return only IDs, counts, and settings.
- **Bluetooth.** Every characteristic was mapped earlier. The ones that
  read content return IDs, counts, or a slot type.
- **Hidden menu options.** Option 20 reports only whether a slot is empty.
- **Verify Region.** The upload's verify step computes a CRC, but over the
  RAM buffer holding the data just received, not over stored slots, and it
  answers only pass or fail.
- **Hex output.** Every format that prints bytes in hex prints a content
  ID, a slot header, or a settings field.

Stored pixels go only to the display. The only routes left are hardware
ones, such as a debug probe on the processor or reading the flash chip
directly. Both mean opening the case, so they aren't planned.

### Unused characteristics

From the firmware, 2026-12-06. The app uses none of these.

- **a000d (write):** only the single byte `be` does anything. It ends any
  connection, stops advertising, and shuts the radio down. The firmware
  then loops, counting down and checking a GPIO pin once a second, before
  restarting. Guess: a shipping or radio-off mode. **Don't write it.**
- **b0005 (write):** no handler is registered, so writes do nothing.
- **b0006 (read, write):** write a content ID (8 bytes) and the firmware
  searches flash slots 16 to 127 for a slot header with that ID (command
  15). Reading b0006 then returns the slot's type in the first byte, or
  `ff` if no slot has the ID. It reads slot headers directly, so guess:
  it also finds orphaned slots. Confirmed 2026-12-06 with
  `tools/beam_probe.py lookup`: an image ID gave `08`, two GIF clip IDs
  gave `18` (0x10 for a GIF frame plus 0x08), and an unknown ID gave
  `ff`. The other seven bytes read `00`.
- **c0005 (read):** the number of slides in the working slideshow
  (command 7, type 4).
- **d0006 (write) and d0007 (read):** d0006 sets a frame index (command
  12, type 0x10) within the GIF clip chosen with d0002. d0007 then reads
  that frame's content ID (command 13). This lists a clip's frames.
  d0007 ignores writes. Confirmed 2026-12-06 with
  `tools/beam_probe.py frames`: clip 5 listed 8 frames and clip 0 listed
  3, matching d0005. Every frame reads back the clip's own ID, so this
  gives frame counts but no per-frame IDs.

### Accelerometer

From the firmware, 2026-12-06. The accelerometer is on I2C address 0x18
and answers `0x33` to its WHO_AM_I register (0x0F), so guess: an ST LIS3DH
or LIS2DH. At startup the firmware writes `0x4F` to CTRL_REG1 (0x20): 50
Hz, low-power mode, X, Y, and Z on. Only factory menu option 2 reads it
(WHO_AM_I and one 8-bit sample per axis). No interrupt is set up, and no
other code reads it, so no feature uses motion.

Confirmed 2026-12-06 with option 2 over USB. It prints `chipId = 0x33, x
= …, y = …, z = …` about three times a second until a line ending
arrives. About 64 counts equal 1 g (the ±2 g range). Typical readings:

| Position | x | y | z |
| --- | --- | --- | --- |
| Flat, display up | 0 | −5 | −65 |
| Standing upright | +60 | −5 | −12 |
| On its side | +10 | −62 | +3 |
| Display down | +15 | −10 | +59 |

### Pins

| Pin | Use | Evidence |
| --- | --- | --- |
| PA0 | Power button, high when pressed | Read by the power button handlers. PA0 is also the STM32's wake-up pin. |
| PD11 | Function button, low when pressed | Read by the function button handlers |
| PA9 | USB power present | Read at startup and in the main loop to decide USB behavior |
| PD2 | Holds the button's power on (guess) | Set high at startup; set low when the button turns itself off |

### Button timers

The firmware times presses with software timers.

| Timer | Length | Starts when | When it runs out |
| --- | --- | --- | --- |
| Power hold | 3 s | Power is pressed | See [Holding power](#holding-power) |
| Power release | 500 ms | Power is released | Counts the presses: one or two |
| Function hold | 3 s | Function is pressed | Long-press event, then starts the panic timer |
| Function release | 500 ms | Function is released | Single- or double-press event |
| Panic | 6 s | The function hold timer runs out | Panic mode, if the function button is still down and panic is enabled |
| Low power | 5 s | Restarted by every button release and by Bluetooth activity | Lets the main loop enter low-power mode |

So a hold is anything over 3 seconds, and a second press must start within
500 ms of the first release to count as a double press.

### What each press does

| Press | Display on | Display off |
| --- | --- | --- |
| Power, once | Sends the single-press-power event, which probably shows the battery level (the FAQ says so) | Turns the display on at brightness 100, then sends the same event |
| Power, twice | Switches between the normal brightness and the button dim level (a000a). Confirmed 2026-12-06 with a000a set to 10. With the usual 70 and 57 the change is hard to see | Turns the display on and switches the brightness the same way |
| Power, hold 3 s | See [Holding power](#holding-power) | Same as with the display on |
| Function, once | Next image, slide, or GIF step (confirmed) | Display stays off (confirmed 2026-12-05). Restarts advertising (confirmed) |
| Function, twice | Previous image | No change found |
| Function, hold 3 s | Long-press event: shows a slideshow. Does nothing when no slideshows are stored (confirmed 2026-12-05) | No change found |
| Function, hold 9 s | Panic mode, if enabled (f service) | Same |
| Both, while starting up on USB | Writes `0xDEADBEEF` to RAM and restarts, the same as factory option 8. Probably enters DFU mode. **Avoid.** | Same |

The function button events don't check whether the display is off. Only a
power press turns the display back on. Every press of either button resets
the auto-dim timer.

The long-press handler (`lpmbEventFromSingleState`) checks the slideshow
count first and returns if it's below 1. Otherwise it sends firmware
command 2 (show content), not command 1 (delete), so holding function is
safe. Confirmed on 2026-12-05 that a 3-second power hold turns the display
off on USB.

### Button presses over BLE

Confirmed 2026-12-05 on USB power: with notifications on for a0008 and
f0002, none arrived for a power press, a function press, a function double
press, a 3-second function hold, or a power double press.

From the firmware, which explains this:

- `entityMgmtSendEvent` only adds the event to an internal queue for the
  firmware's own state machine. It doesn't touch BLE.
- Only three functions send notifications: one for the a service, one for
  e0001 (transfers), and one for the f service.
- The a-service one updates a0008 with 8 bytes about the content being
  shown, and notifies only from the display handlers for slideshows and
  for the case where no content is active. Guess: a0008 notifies when a
  slideshow moves to its next slide. The bytes come from a slot-header
  lookup, so a0008 probably describes the slide, not the button.
- The f-service one is called from the panic code. Guess: with panic
  turned on (a000e), a long function hold notifies f0002. That's the only
  press the Mac could hear about directly.

**Detecting function presses by polling a0001.** Confirmed 2026-12-05 on
USB power: reading a0001 once a second while connected showed every
change. Three single presses moved `0x269a4` → `0x269a9` → `0x269ac` →
`0x269ab`, and a double press went back to `0x269ac`. Each change showed
up within a second. "Next" follows the order of the image list (see
[Listing content](#listing-content)), and a double press goes to the
previous item. So a connected Mac can tell what the user switched to,
though it can't tell a press from a switch made by another device or a
slideshow.

### SOS mode

From the firmware, 2026-12-05. Tested the same day on USB power with
`tools/beam_sos.py`; results are below the description.

The SOS ("panic") feature is a state machine with six states:

| State | Meaning |
| --- | --- |
| Idle | SOS is off |
| Wait for button | SOS is on, waiting for a long function hold |
| Wait for delivered 1 | The hold happened; notifying the phone |
| Flash red/white | The phone acknowledged once |
| Wait for delivered 2 | Waiting for the second acknowledgment |
| Flash green/white | The phone acknowledged twice |

How it runs:

1. Writing `01` to a000e turns SOS on (Idle → Wait for button). Writing
   `00` turns it off, from any state, and stops its timers. The handler
   doesn't save the setting. Guess: SOS is off again after a restart.
2. Holding function for 9 seconds (the 3-second hold plus the 6-second
   panic timer) sends f0002 a notification with the value `01`. If no
   acknowledgment comes, a timer resends it, counting `02` and `03`, and
   then gives up and goes back to waiting for a hold.
3. Any write to f0001 (`PANIC_DELIVERED`) acknowledges. The first flashes
   the display red and white, and the second green and white. Each flash
   is three cycles of 500 ms color and 500 ms white, about 3 seconds.
   After the green flash, the display returns to its content, and SOS
   waits for the next hold.
4. f0003 (`PANIC_FLASHING`) turns the colors on (`01`, the value read) or
   off (`00`). With `00`, the states and timing are the same but the
   display doesn't change color.

A write to f0001 does nothing unless a hold started the sequence, so the
Mac can't flash the display by itself. The resend timer is about 2 s (confirmed).

What this allows: a 9-second function hold is the one press that reaches
the Mac directly, and the Mac can confirm it by flashing the display.

**Test results (confirmed 2026-12-05):**

1. With a000e = `01`, a 10-second function hold sent f0002 `01`. With no
   answer, the button resent `02` 2.0 s later and `03` 2.1 s after that,
   then stopped.
2. Answering the first notification with a write of `01` to f0001 flashed
   the display red and white. A second write 5 s later flashed it green
   and white. The display then returned to its content.
3. With a000e = `00`, a 10-second function hold sent nothing and changed
   nothing on the display.

Not yet tested: f0003 = `00` (flashing without colors), and whether SOS
stays on after a restart.

### Holding power

When the power hold timer runs out, the firmware checks PA9:

- **On USB power:** It saves the entity data and the settings database to
  flash, sets the brightness to 0, and marks the display as off. Nothing
  else stops. This matches the 6-second hold confirmed earlier: the uptime
  kept counting and `isDirty` became `false`.
- **On battery:** It turns the button off. It saves to flash, drives PE3
  and PD2 low, waits for the power button to be released, and then restarts
  the processor. Without USB power, dropping PD2 probably cuts the power
  before the restart happens.

So the firmware's threshold is 3 seconds. The FAQ says 5, and the owner
measured about 6; part of the difference might be how long the press takes
to register.

The firmware has no code that restarts the button when power is held
longer on USB. The restart seen on 2026-12-03 after a longer hold probably
came from hardware, such as the charger chip or the nRF52832. Guess.

### Turning on from battery

At startup without USB power, the firmware waits 3 seconds and then sets
PD2 high. So power must stay held through that wait, or the button turns
off again. This explains the FAQ's 5-second hold to turn the button on.
Guess.

### Auto dim and auto off

- **Auto dim (a000b):** The setting is in seconds. When the timer runs out,
  the brightness drops to the button dim level (a000a). Any button press
  restores the normal brightness and restarts the timer. Confirmed
  2026-12-06 on USB power: with 300 s, the display dimmed about 5 minutes
  after a function press, and a function press brought it back.
- **Auto off (a000c):** The setting is in seconds. When it runs out, the
  button turns off the same way as a power hold on battery. Auto off is
  turned off while USB power is connected and turned back on when it's
  unplugged. Tested 2026-12-06 on battery: set to 300 s, it turned the
  display off within 47 seconds, because the last button press was about
  18 minutes earlier. A 5-second power hold turned it back on, and the
  setting (300) survived. So auto dim and auto off both count from the
  last button press, not from the write or the last connection. A Mac app
  that turns either on should warn that it can take effect at once.

### Auto adjust

From the firmware, confirmed 2026-12-06. With a0003 = `01`, the button reads
the ambient light sensor (behind a small hole on the front) as ADC counts
÷ 4096 × 1.8 V and sets the brightness from this table. The stored
brightness (a0002) doesn't change, so a0002 still reads its old value.

| Sensor voltage | Brightness |
| --- | --- |
| Below 0.36 V | 60 |
| 0.36 to 0.71 V | 70 |
| 0.71 to 1.07 V | 80 |
| 1.07 to 1.43 V | 90 |
| 1.43 V and up | 100 |

A flashlight on the front made the display brighter, and it dimmed back
once the light was taken away (confirmed).

### Settings tests

On 2026-12-06, each setting was read, changed, and restored over BLE, on
USB power. Starting values: a0002 70, a0003 0, a0005 300, a000a 57, a000b
0, a000c 0. All were restored afterward. Confirmed:

- **Brightness (a0002):** 20 dimmed the display at once, and 70 restored it.
- **Dim level and double press (a000a):** with a000a at 10, a double press
  of power dimmed the display visibly.
- **Auto dim (a000b):** 300 dimmed the display about 5 minutes after the
  last press. A function press restored full brightness.
- **Rejected values:** writing 60 to a000b returned no error, but a000b
  still read 0. A Mac app must read a setting back to know whether a
  write took effect.
- **Auto adjust (a0003):** see [Auto adjust](#auto-adjust).

### Low-power mode

Five seconds after the last button release, the main loop puts the
processor into STM32 stop mode. It doesn't do this while Bluetooth is
active or while certain charger states hold. It sets a real-time clock
wake-up for the shortest of the auto-dim time, the auto-off time, and the
slideshow interval, capped at 30 seconds and shortened by 5 seconds. A
button press also wakes it. Whether the display keeps its image in stop mode
isn't known. Guess: it does, because the panel has its own memory.

### Uploads on battery

From the firmware, 2026-12-06. An upload on battery then worked (see
[Battery tests](#battery-tests)); the details below are from the firmware
only:

- **No battery check found.** The BLE transfer request (0x0800cdf2) and
  start (0x0800d096) handlers don't check the charge or USB power.
- **The button stays awake.** The transfer request sets a flag (read by
  0x0800c90e), and the main loop doesn't enter stop mode while it's set.
- **A lost connection resets the transfer.** The disconnect handler
  (0x0800d7a4) clears the transfer state and the flag, so an interrupted
  upload doesn't keep the button awake.
- **Saving waits.** Below 5% charge (guess: the value compared at
  0x080086bc is the percentage), the main loop saves the settings and the
  entity data to flash, but not during a transfer. So avoid uploads on a
  nearly empty battery.

### Battery tests

On 2026-12-06, with the USB cable unplugged. Confirmed:

- **Connecting and reading work on battery.** 2a19 read 100% just after
  unplugging, then 99%, 98%, and 97% over the next 7 minutes, with a
  Bluetooth connection held open the whole time.
- **Uploading an image works on battery.** `samples/usb_test.png` (11,480
  JPEG bytes) uploaded over BLE as `0x7e570043` in 8.4 s. Every reply was
  `00`. Afterward a0001 read the new ID, b0001 went from 49 to 50, and
  a0006 from 63 to 62. 2a19 read 99% before and after. The display showed
  the image, upright. Deleting it with b0004 also worked on battery: the
  image list, free slots, and clip count matched those from before.
- **A connection keeps the button advertising.** After a 7-minute
  connection with no button presses, a scan found the button 1.7 s after
  the disconnect. So the 6-minute window counts from the end of the last
  connection, not its start.
- **Auto off turns off the display only.** See
  [Auto dim and auto off](#auto-dim-and-auto-off). Afterward the
  config dump's uptime was unbroken (176,910,336 ms), so the processor
  didn't restart and didn't lose power. This contradicts the guess in
  [Holding power](#holding-power) that dropping PD2 cuts the power.
- **Plugging USB back in showed no charging screen.** The display kept
  playing the current GIF clip. The firmware sends a charger-inserted
  event (see [Charging](#charging)), so guess: a charging screen appears
  only when one is set (c0009, or `charging_logo_slot`), and none is.
- **Battery gauge (factory option 4):** 4191 mV, 100%, "Charging" before
  unplugging; 4096 mV, 97%, "Charging" after about 10 minutes on battery.
  2a19 matched the gauge's percentage both times.

### Charging

When USB power arrives, the firmware sends a charger-inserted event (event
6), which probably shows the charging screen (`.charging_logo_slot` in the
config dump). On 2026-12-06 no charging screen appeared on replug: the
display kept playing the current GIF clip (confirmed). The config dump
shows `charging_logo_slot = 0, inactive`.

### Power tests on the button

These tests came before the firmware analysis.

**The power button doesn't restart the button.** Confirmed 2026-12-03:
holding the power button for about 6 seconds turns the display off, and
holding it again turns it back on. Afterward the uptime in the config dump
had kept counting (181,858,667 ms, against 178,727,791 ms about 50 minutes
earlier), and the USB serial port stayed up throughout. So it's a display
sleep, not a restart. `isDirty` changed from `true` to `false`, so turning
the display off probably saves the database to flash. The orphaned slots
were unchanged. The firmware explains this: see
[Holding power](#holding-power). ("Holding it again turns it back on"
fits a hold shorter than 3 seconds, which the firmware treats as a single
press.)

**Holding the power button longer restarts the button.** Confirmed
2026-12-03: a longer hold (over 6 seconds; exact time not measured) made the
USB serial port drop for about one second, and the uptime afterward started
near zero. The display stayed off after the restart. The restart didn't
clear the orphaned slots: all 31 slots of `0x010f6f` remained, and only
slots 126 and 127 were `NONE`.

**Recovering a dark display.** After that restart, the processor ran
normally on USB power (uptime counting, serial menu working, settings
intact), but the display stayed dark. Holding power for 5 or 10 seconds
and pressing the function button did nothing, and nothing was printed over
USB. Factory menu option 5 ran but the display stayed dark, so the display
wasn't powered. What worked, 2026-12-03: unplug USB, hold power for 5
seconds, then for 30 seconds, then plug USB back in. The button started up
again (uptime near zero) and showed a photo within 5 seconds. Which step
mattered is unknown. Guess: the long hold while on USB left the button in a
charging-only state with the display unpowered.

## Advertising

| Field | Value | Status |
| --- | --- | --- |
| Device name | `BEAM_` plus six hex digits, for example `BEAM_A1B2C3` | Confirmed |
| Advertised service UUIDs | None seen in the scan | Confirmed |
| Manufacturer data | None seen in the scan | Confirmed |
| Fast advertising | Every 152.5 ms for 180 s | From the firmware |
| Slow advertising | Every 500 ms for the next 180 s | From the firmware |
| After 6 minutes | Stops advertising until a press of either button (or probably a disconnect) restarts it | Confirmed by tests; see [Connection](#connection) |

## Connection

- **MTU:** 247 bytes on macOS, so each write can carry up to 244 bytes of
  data. Confirmed.
- **One connection at a time:** Confirmed 2026-12-03: while LightBlue on
  the owner's phone held a connection, scans from the Mac didn't find the
  button. Close LightBlue and the BEAM app first.
- **Reading `38bb0009` disconnects the button.** The first explorer run on
  2026-12-03 lost the connection on that read, and every read after it
  failed. Both tools skip or warn about it. Confirmed once.
- **The button accepts connections while the display is off.** Confirmed
  2026-12-03 on USB power: with the display turned off by a power hold,
  reads of a0006, a0008, and 2a19 worked right after the display went off
  (1.6 s in all) and again 60 seconds later (2.4 s). With the display on,
  the same reads took 3.9 s. Connecting doesn't turn the display on.
- **The button stops advertising after a while without a connection.**
  Confirmed 2026-12-04 on USB power: with the display off and no connection
  for 11 minutes, a 60-second scan didn't find the button. One press of
  power woke the display, and the next scan found the button in 0.1 s. An
  earlier 10-second scan, after an unknown idle time, also missed it.
  The display doesn't matter: with the display on and no connection for 11
  minutes, a 60-second scan also missed the button (confirmed 2026-12-04).
  So an app should ask the user to press power when a scan doesn't find
  the button. Use `beam_char.py --scan SECONDS` to scan for longer, and
  `--wait TIME` to time idle tests.
- **Advertising runs for 6 minutes, then stops.** From the firmware: the
  STM32 runs the Bluetooth stack and uses the nRF52832 only as the radio
  (Nordic's serialization transport). It advertises fast for 180 seconds
  and slowly for 180 seconds (see [Advertising](#advertising)), then stops;
  the firmware logs `idle advertising` and calls `sleep_mode_enter`.
  Advertising probably restarts after a disconnect and after a power press.
  Matches the tests above. Confirmed 2026-12-04: 5 minutes after a power
  press, inside the slow-advertising window, a scan found the button in
  1.8 s. Confirmed 2026-12-05: 6.5 minutes after a power press, a
  20-second scan missed the button.
- **A function press also restarts advertising.** Confirmed 2026-12-05 on
  USB power: after 7 minutes with no press or connection, a scan started,
  the owner pressed function once, and the scan found the button after
  10 s. So an app can ask the user to press either button.

## GATT services and characteristics

Values were read on 2026-12-03. "Short name" is the name `tools/beam_char.py`
accepts. "App name" is the constant name in the official Android app, version
1.8.5 (see [Source of the app names](#source-of-the-app-names)). An app name
is confirmed from the app's code, but how the button reacts to a write is
untested unless the row says otherwise.

All multi-byte numbers are little-endian. Confirmed from the app's code.

### Dangerous writes

The app uses these writes to delete data. **Never send them** without the
user's explicit approval:

| Characteristic | Value | Effect in the app |
| --- | --- | --- |
| a0002 (`BRIGHTNESS`) | `de` | **Erases the button** (`eraseDevice`). A brightness write of 222 is the erase command, so check every brightness value before writing it |
| a0009 (`BOND_RESET`) | `bd` | Resets Bluetooth pairing |
| a000d | `be` | Not used by the app. From the firmware: disconnects, stops advertising, and shuts the radio down, then waits on a pin and a countdown before restarting. How to recover is unknown |
| b0004 (`REMOVE_BEAM`) | Content ID | Deletes an image |
| c0004 (`SLIDE_REMOVE`) | Content ID | Deletes a slideshow |
| d0004 (`DELETE_GIF`) | Content ID | Deletes a GIF clip |

### Service A: `72530000-742a-4d46-b9da-685278cf4f1a` (settings)

App name: `BEAM_SETTINGS`.

| Short name | Properties | Value read | App name | Notes |
| --- | --- | --- | --- | --- |
| a0001 | read, write | `a8 69 02 00 00 00 00 00` | `ACTIVATE_ENTITY` | Write a content ID (8 bytes) to show that content. Reads back the ID on screen: `0x0269a8` is GIF clip 0, the active entity |
| a0002 | read, write | `46` (70) | `BRIGHTNESS` | Brightness, 0–100; larger values are cut to 100 (from the firmware). Takes effect at once (confirmed). **`de` erases the button** |
| a0003 | read, write | `00` | `AUTO_ADJUST` | `01` sets the brightness from the light sensor (confirmed); `00` is off. Other values are rejected. See [Auto adjust](#auto-adjust) |
| a0004 | not seen | | `EXPRESSION_INTERVAL` | Not in the first survey |
| a0005 | read, write | `2c 01` (300) | `IDLE_SECONDS` | Accepts only 0, 300, 1200, 3600, or 7200 (from the firmware). Nothing else reads it. Guess: no effect |
| a0006 | read | `26` (38) | `FREE_SPACE` | Free slots. Matches `numFreeSlots = 38` in the entity manager dump. Not temperature |
| a0007 | read, write | `a4 e9 9f 60` | `CONFIG_ID` | After each upload, the app writes the current Unix time here. So `2021-05-15 15:32:52 UTC` is probably the time of the last upload from the app. Also named `SLIDE_SHOW_SET_MODE` in the app |
| a0008 | read, notify | `00 00 00 00 19 00 00 00` | `ACTIVE_ID` | Not used in the transfer code. Read the same in every test through 2026-12-04, whatever was on screen. Meaning unknown |
| a0009 | write | | `BOND_RESET` | **`bd` resets pairing** |
| a000a | read, write | `39` (57) | `BUTTON_DIM_LEVEL` | Brightness for auto dim and the double press of power, 0–100 (confirmed). Larger values are rejected |
| a000b | read, write | `00 00` | `AUTO_DIM` | Seconds: only 0 (off), 300, 1200, 3600, or 7200. Other values are acknowledged but not stored (confirmed). See [Auto dim and auto off](#auto-dim-and-auto-off) |
| a000c | read, write | `00 00` | `AUTO_OFF` | Seconds: the same five values as a000b (from the firmware). Ignored while on USB power |
| a000d | write, write without response | | None | The app doesn't use it. **`be` disconnects and shuts the radio down** (from the firmware); other values are ignored. See [Unused characteristics](#unused-characteristics) |
| a000e | write | | `PANIC_ENABLE` | SOS feature |

### Service B: `5e820000-db47-421a-99df-ce241f539bb9` (images)

App name: `STATIC_SERVICE`.

| Short name | Properties | Value read | App name | Notes |
| --- | --- | --- | --- | --- |
| b0001 | read | `4a` (74) | `BEAMS_COUNT` | Number of image frames, counting every GIF frame. Matches `numImages`. Read `31` (49) on 2026-12-05 |
| b0002 | write | | `BEAM_INDEX` | Write a position (1 byte) in the frame list to choose what `b0003` reports. Sets an index in RAM only (firmware command 12), and the firmware rejects 112 or more. Confirmed 2026-12-05. See [Listing content](#listing-content) |
| b0003 | read | `ff` × 8 | `BEAM_ID_AT_INDEX` | Content ID of the image at the chosen index (firmware command 13) |
| b0004 | write | | `REMOVE_BEAM` | **Deletes an image** (firmware command 1, which logs `Deleting image...`) |
| b0005 | write | | None | Not used by the app. The firmware registers no handler, so writes do nothing |
| b0006 | read, write | `00` × 8 | None | Not used by the app. Write a content ID (8 bytes), then read: the first byte is the slot type, `08` for an image, `18` for a GIF clip, or `ff` if no slot has the ID (confirmed 2026-12-06) |

### Service C: `38bb0000-064f-4251-9929-f00f49b22d1b` (slideshows)

App name: `SLIDE_SHOW_SERVICE`.

| Short name | Properties | Value read | App name | Notes |
| --- | --- | --- | --- | --- |
| c0001 | read | `fe` (-2) | `SLIDE_SHOW_INSTANCES` | Number of slideshows. `fe` before any slideshow was created, `01` with one, `00` after it was deleted (confirmed 2026-12-05) |
| c0002 | write | | `SLIDE_SHOW_INSTANCES_IDLE` | |
| c0003 | read, write | `ff` × 8 | `SLIDE_SHOW_UNIQUE_ID` | |
| c0004 | write | | `SLIDE_REMOVE` | **Deletes a slideshow** |
| c0005 | read | `00` | None | Not used by the app. Number of slides in the slideshow chosen with c0002 or c0003 (from the firmware) |
| c0006 | write | | `SLIDE_SHOW_IMAGE_INDEX` | |
| c0007 | read, write | `ff` × 8 | `SLIDE_SHOW_IMAGE_ID` | Content ID of the slide chosen with c0006. Works (confirmed 2026-12-05) |
| c0008 | read, write | `0a 00` (10) | `SLIDE_SHOW_EXPRESION_INTERVAL` | Seconds per slide, 2 bytes. Only 5, 10, 20, 30, 60, 300, 1200, or 3600 are accepted (from the firmware); 3 and 15 were ignored. 20 and 5 work, and a write takes effect on the running slideshow (confirmed 2026-12-06) |
| c0009 | read, write | Reading disconnects | `SLIDE_SHOW_CHARGING_BEAM` | Content ID shown while charging. **Don't read** |

### Service D: `99ce0000-4d11-4477-b0fc-cf126889724c` (GIF clips)

App name: `GIF_SERVICE`.

| Short name | Properties | Value read | App name | Notes |
| --- | --- | --- | --- | --- |
| d0001 | read | `06` (6) | `GIF_COUNT` | Matches `numGifClipEntities` |
| d0002 | write | | `GIF_INSTANCE_INDEX` | Write a GIF clip instance (1 byte) to choose what d0003 and d0005 report. Confirmed 2026-12-05 |
| d0003 | read, write | `1a 6d 02 00 00 00 00 00` | `GIF_ID` | Content ID. Written before a GIF upload. Read back as clip 6's ID |
| d0004 | write | | `DELETE_GIF` | **Deletes a GIF clip** |
| d0005 | read, write | `0d` (13) | `FRAME_COUNT` | Written before a GIF upload. Reads the frame count of the clip chosen with d0002 (confirmed 2026-12-05) |
| d0006 | write | | None | Not used by the app. Frame index (1 byte) within the clip chosen with d0002 (confirmed 2026-12-06) |
| d0007 | read, write | `ff` × 8 | None | Not used by the app. Reads the content ID of the frame chosen with d0006: every frame carries the clip's ID, and indexes past the end read `ff` × 8 (confirmed 2026-12-06). Writes do nothing (from the firmware) |

### Service E: `5cee0000-f17a-43c4-b4c6-1771fca1bc8f` (data transfer)

App name: `DATA_TRANSFER_SERVICE`. This is the image upload channel, not
firmware update. Confirmed from the app's code. See
[Image transfer](#image-transfer).

| Short name | Properties | Value read | App name | Notes |
| --- | --- | --- | --- | --- |
| e0001 | write, notify | | `DATA_CONTROL` | Transfer commands. The app turns on notifications before a transfer but never reads them |
| e0002 | write without response | | `DATA_TRANSFER` | File data, in 20-byte chunks |
| e0003 | read | `00 10 00 00` (4096) | `SEGMENT_SIZE` | Bytes per segment |

### Service F: `40310000-2a7c-466f-bda2-fa0b0efd3786` (SOS)

App name: `PANIC_BUTTON_SERVICE`.

| Short name | Properties | Value read | App name |
| --- | --- | --- | --- |
| f0001 | write | | `PANIC_DELIVERED` |
| f0002 | read, notify | `00` | `PANIC_ACTIVATE` |
| f0003 | read, write | `01` | `PANIC_FLASHING` |

### Standard services

| Service | Characteristic | Short name | Value read |
| --- | --- | --- | --- |
| Device Information (`180a`) | Manufacturer Name String | 2a29 | `BeamAuthentic` |
| Device Information (`180a`) | Serial Number String | 2a25 | Not read. Likely a serial number |
| Device Information (`180a`) | Hardware Revision String | 2a27 | The Plant Serial Number (PSN). The app calls it `SERIAL_NUMBER`. Value not recorded |
| Device Information (`180a`) | Firmware Revision String | 2a26 | `1.5.88`, the same as the STM32 firmware version |
| Battery Service (`180f`) | Battery Level | 2a19 | `64` (100%), on USB power |

## Image transfer

Everything in this section comes from the official Android app's code,
version 1.8.5. Both the single image and the GIF sequences are **confirmed
on the button** (2026-12-03, see [First upload](#first-upload) and
[First complete GIF upload](#first-complete-gif-upload)).

### Image format

- The app sends a **JPEG file**, not raw pixels. Images are 400×400
  (`BEAM_BMP_DEFAULT_SIZE = 400`).
- The app **rotates each image 180 degrees** before encoding it. Confirmed
  on the button: a rotated upload displays upright.
- JPEG quality is 85 for a single image and 55 for each GIF frame.
- A GIF is sent as one JPEG per frame, with each frame's duration.

### Content IDs

Each piece of content has an 8-byte content ID. The official app used IDs
from its server. Any unused 64-bit value probably works. Guess.

### Control messages

Written to e0001 (`DATA_CONTROL`). Numbers are little-endian.

| Message | Bytes |
| --- | --- |
| Request transfer | `06` |
| Start transfer | `01`, file type (1 byte), file size (4 bytes), content ID (8 bytes) |
| Start GIF frame | `01 01`, frame size (4 bytes), content ID (8 bytes), frame number (1 byte), frame duration in units of 10 ms (2 bytes) |
| Start segment | `02`, offset of the segment in the file (4 bytes) |
| End segment | `03`, CRC of the segment (4 bytes) |
| Verify file | `04 00 00 00 00`, file size (4 bytes), CRC of the whole file (4 bytes) |
| End transfer | `05` |
| End GIF frame | `05 01` |
| End GIF | `05 03` |

File types: `01` single image, `02` slideshow, `03` GIF clip, `04` content.

### Single image sequence

1. Read a0006 (`FREE_SPACE`) and check that at least one slot is free.
2. Turn on notifications for e0001.
3. Write `06` (request transfer) to e0001.
4. Write the start transfer message to e0001, with file type `01`.
5. Read e0003 (`SEGMENT_SIZE`), which was 4096.
6. Split the JPEG file into segments of that size. For each segment:
   1. Write the start segment message to e0001, with the segment's offset.
   2. Write the segment to e0002 in 20-byte chunks. The app waits 4 ms
      between chunks and 10 ms after every fifth chunk.
   3. Write the end segment message to e0001, with the segment's CRC.
7. Write the verify file message to e0001.
8. Write `05` (end transfer) to e0001.
9. Write the current Unix time (4 bytes) to a0007 (`CONFIG_ID`).
10. Write the content ID to a0001 (`ACTIVATE_ENTITY`) to show the image.

The app waits for each write to complete before sending the next. It waits
100 ms before each start segment message and 250 ms before each end segment
message.

### GIF sequence

1. Write the content ID to d0003 (`GIF_ID`). The app writes it twice.
2. Write the frame count (1 byte) to d0005 (`FRAME_COUNT`).
3. Turn on notifications for e0001.
4. For the first frame, write `06`, and then a start transfer message with
   file type `03` and the frame count in place of the file size.
5. For each frame, write a start GIF frame message, send the frame's
   segments as for a single image, write the verify file message, and then
   write `05 01` (end GIF frame).
6. After the last frame, write `05 03` (end GIF).
7. Write a0007 and a0001 as for a single image.

### Slideshow sequence

From the Android app (`SlideShowContentUploadManager` and
`ReadBeamContentHelper`, version 1.8.5), 2026-12-05. Tested the same day
with `tools/beam_slideshow.py`; see [Slideshow test results](#slideshow-test-results).

A slideshow is a list of content IDs. Each slide is an ordinary stored
image or GIF clip, uploaded first with the usual sequences (the app uploads
only the slides the button doesn't have, and doesn't show them). Then:

1. Write the slideshow's ID (8 bytes) to c0003 (`SLIDE_SHOW_UNIQUE_ID`).
   The app writes it twice.
2. For each slide, starting at 0: write its position (1 byte) to c0006
   (`SLIDE_SHOW_IMAGE_INDEX`), then its content ID (8 bytes) to c0007
   (`SLIDE_SHOW_IMAGE_ID`).
3. Write the seconds per slide (2 bytes) to c0008. The app raises anything
   below 10 to 10.
4. Write the charging screen's ID (8 bytes) to c0009: the ID of one of the
   slides, or 0 for none. The firmware rejects a slot that isn't in the
   slideshow (`Slot does not belong to selected Slide Show`).
5. Write a0007 and a0001 as for a single image.

The app's constant for c0007 has a typo (`638BB0007-…`). Android's lenient
UUID parser drops the extra leading digit, so the app probably reached
c0007 after all.

The app only puts GIF clips in a slideshow on firmware 1.4.2 or later
(`LOWEST_FW_VERSION`). This button has 1.5.88.

**Listing slideshows (from the app):** read c0001 for the count. For each
index, write it (1 byte) to c0002 (`SLIDE_SHOW_INSTANCES_IDLE`) and read
the slideshow's ID from c0003. c0001 reads `fe` (-2) before any slideshow
was ever created, then the plain count (confirmed).

**Deleting a slideshow (from the firmware):** writing its ID to c0004
removes the slideshow's list but doesn't erase any slots, so its slides
stay stored. If the slideshow was on screen, the button shows other content.

#### Slideshow test results

On 2026-12-05, three 400×400 test images (red, green, and blue) were
uploaded and put in slideshow `0x7e570030`. Everything was deleted
afterward, and factory menu option 15 showed 49 images and 63 free slots,
as before. Confirmed:

- **Creating works.** After the sequence, c0001 read `01`, c0003 the
  slideshow's ID, and the display played the slides in order, looping.
- **a0001 reports the slide on screen,** not the slideshow's ID.
- **a0008 notifies each slide change** with the new slide's ID (8 bytes).
  A Mac can follow a slideshow without polling.
- **Slides change every 10.7 s** with a 10 s interval: about 0.7 s goes to
  loading each slide.
- **A function press shows the next slide** and restarts the slide timer.
  a0008 notifies the change.
- **Listing:** writing 0 to c0002 then reading c0003 gave the slideshow's
  ID. c0003 also held that ID from the creation writes, so this doesn't
  yet prove that c0002 selects the entry.
- **The interval can't be changed.** Creating the slideshow with 3 s, or
  writing 3 or 15 to c0008 afterward, left c0008 at 10 and the timing at
  10.7 s. Explained later from the firmware: c0008 accepts only 5, 10,
  20, 30, 60, 300, 1200, or 3600 s (see open question 3). The slide timer is
  `now + interval × 1000` ms with no minimum, and one function treats an
  interval of 5 specially.
- **Deleting works.** c0004 with the slideshow's ID set c0001 to `00` and
  c0003 to `ff` × 8. The three slides stayed stored as ordinary images,
  and b0004 then deleted them.
- **The global `secondsTIlNextExpression`** (factory menu option 16) read
  `0x1e` (30) throughout, so it isn't the slideshow interval either.

Not tested: the charging screen (c0009) and a 3-second function hold
with a slideshow stored.

**Second test, 2026-12-06:** slideshow `0x7e570031` of three stored GIF
clips (0x269a9, 0x269ab, 0x269ac), created with a 20 s interval. c0008
read back 20, and slides changed 20 s apart. Writing 5 to c0008 while it
ran gave changes every 5 s (polled once a second). GIF clips work as
slides, and a0001 reports the clip on screen. a0008 sent no
notifications, and the slideshow stalled while they were on; see open
question 3. Deleting it with c0004 left all clips stored (49 frames, d0001
`04`), and c0008 still read 5 afterward.

### First upload

On 2026-12-03, `tools/beam_upload.py` sent a 44,199-byte JPEG (11 segments)
as a single image with content ID `0xb36c0ae0`. It took 21 seconds.
Confirmed:

- No pairing was needed. The writes worked on an unpaired connection.
- The button sent a notification of `00` on e0001 after each control
  message (request, start, start segment, end segment, verify). That's
  probably an acknowledgment. No notification arrived within a second after
  `05` (end transfer).
- Afterward, factory menu options 14 and 15 showed the image stored in slot
  125 with `uniqueID = e00a6cb3…`, `numImages` up from 74 to 75,
  `numFreeSlots` down from 38 to 37, and the active entity changed to
  `SFFS_IMAGE_TYPE`.
- Before the upload, a0001 read `0x0269a9`, GIF clip 3, which matched the
  active clip. So a0001 reports the content on screen.

The photo then appeared on the display, upright and centered. This confirms
that images must be rotated 180 degrees before encoding. Confirmed.

### First GIF upload

On 2026-12-03, `tools/beam_upload.py` sent the three-frame
`samples/count123.gif` as clip ID `0xb49cf748`. Confirmed:

- Frames 0 and 1 were accepted (`00` after every message) and stored in
  slots 126 and 127, the last two slots that had never been used.
- Frame 2 was rejected. After its start frame message, the button sent `07`.
  The later messages for that frame got `0d`, `09`, and `10`. The end frame
  and end GIF messages still got `00`.
- Factory menu option 15 then showed clip 7 with `numImages = 3` but only
  slots 126 and 127, as the active entity. `numFreeSlots` dropped from 37 to
  35.
- The display played the clip: the red 1 for one second, then the green 2
  for two seconds. So the button kept the three 1-second frame times and
  held frame 1 through the missing frame 2.
- The start frame acknowledgment took about 2.5 seconds for frames 0 and 1,
  probably while the button erased a 512 KB slot. For frame 2, `07` came
  back at once.

**No fresh slots (guess):** `numFreeSlots` counts 35 free, but the button
only wrote to slots that had never been used (125–127, `Valid = 0`, type
`NONE`). The other "free" slots still hold old data with `Valid = 1`. So
`07` probably means no usable slot. Resolved later: deleting content erases
its slots, and uploads then reuse them (confirmed; see
[Deleting content](#deleting-content) and
[First complete GIF upload](#first-complete-gif-upload)).

**Notification codes:** `00` means OK. `07` means no usable slot
(confirmed 2026-12-05; see [Content limits](#content-limits)). `11` after
end transfer probably means the JPEG couldn't be decoded, such as one that
isn't 400×400 (confirmed for size). `0d`, `09`, and `10` came back for messages sent after a
rejected start, so they probably mean "no transfer in progress" or similar.

### First complete GIF upload

After three clips were deleted to free space, `tools/beam_upload.py` sent
`samples/count123.gif` again. The display played all three frames, one
second each, in order and upright. Confirmed over USB: the clip took the
freed entry at index 0, with its 3 frames in slots 42, 43, and 52. So the
button reuses the lowest erased slots and the lowest free clip entry.

### Listing content

Confirmed 2026-12-05 with `tools/beam_list.py` on USB power, and checked
against factory menu option 15:

- **Images (b service):** b0001 gives the number of frames in the button's
  image list, which holds every single image and every GIF frame. For each
  position from 0 to b0001 − 1, write the position (1 byte) to b0002 and
  read the 8-byte content ID from b0003. The order matches the
  `[Images] flashSlots` list in the USB dump, and each clip's frames are
  next to each other. Positions past the end read `ff` × 8.
- **GIF clips (d service):** d0002 takes a clip instance from 0 to 21, the
  `GIFClip[nn]` numbers in the USB dump. d0003 then gives the clip's ID and
  d0005 its frame count. Empty instances read `ff` × 8. d0001 holds the
  clip count minus one.
- **Telling single images from GIF frames:** an ID in the image list that
  isn't a GIF clip ID is a single image.

The listing on 2026-12-05 found 49 frames: three single images (one frame
each) and five GIF clips with 3, 6, 8, 13, and 16 frames. GIF instances 1
and 2 were empty. Each clip's frame count in d0005 matched the number of
its frames in the image list and the USB dump. The orphaned slots don't
appear in either list.

Each index took under 0.1 s, so a full listing of 112
positions and 112 clip instances took about 20 s. An app can stop at
position b0001 − 1 and save most of that time.

### Showing content

Confirmed 2026-12-05 on USB power: writing a stored content ID (8 bytes) to
a0001 switches the display to that content right away, and a0001 reads
back the new ID. A single image (`0x26d11`) showed as a still image, and
a GIF clip (`0x269ac`) played. Writing the original ID (`0x269ab`) back
restored the display. So the app can show any item from the content list
without uploading it again.

### Deleting content

From the app's code: to delete a GIF clip, write its 8-byte content ID to
d0004 (`DELETE_GIF`). Images use b0004 and slideshows c0004 the same way.
The app waits 300 ms per frame for a GIF deletion.

**Tested 2026-12-03 for a GIF clip:** writing `48 f7 9c b4 00 00 00 00` to
d0004 deleted the broken test clip. Confirmed with factory menu options 14
and 15:

- Slots 126 and 127 went back to `Valid = 0`, type `NONE`, ID all `ff`. So
  deleting erases the slots, and they're usable again.
- The clip left the GIF list (`numGifClipEntities` back to 6), and
  `numFreeSlots` went from 35 back to 37.
- The display switched to clip 6.

**Deleting real clips, 2026-12-03:** at the owner's request, clips 0–2
(`0x0269a8`, `0x0269a6`, `0x0269ad`; 14, 3, and 12 frames) were deleted by
writing each ID to d0004, about 5 seconds apart. Confirmed over USB: all 29
of their slots became `NONE`, so 31 slots are now usable. `numFreeSlots`
went to 66 (31 usable plus 35 orphaned), `numImages` to 46, and the clip
list kept clips 3–6. `numGifClipEntities` reads 3 with 4 clips listed.
After the next upload it read 4 with 5 clips (indexes 0 and 3–6), so it
holds the number of clips minus one. Confirmed.

**Deleting a single image with b0004.** Confirmed 2026-12-05 on USB power:
an 8 KB test image uploaded with ID `0x7e570001` appeared at the end of the
image list (position 49, count 50). The display was switched back to other
content with a0001 first. Writing the ID (8 bytes) to b0004 then removed
it: the count returned to 49, position 49 read `ff` × 8, and the USB dump
showed 63 free slots, the same as before the upload. Other content was
unchanged. Deleting the content that's on screen is untested.

### Orphaned slots

The 35 other slots counted as free aren't in the image list, but they still
hold old data with `Valid = 1`, so uploads can't use them. Their IDs don't
belong to any current image or clip (confirmed 2026-12-03; a 36th was
found 2026-12-17, see below):

| Content ID | Slots | Type |
| --- | --- | --- |
| `0x010f6f` | 16–39, 45–51 (31 slots) | GIF frames |
| `0x01280f` | 40 | Image |
| `0x012df6` | 41 | Image |
| `0x015df1` | 44 | Image |
| `0x01a984` | 80 | Image |
| `0x7e570014` | 57 | Image. Found 2026-12-17. The `7e57` prefix matches the test IDs the tools use, so guess: a leftover from a USB or BLE test |

This is probably content the button dropped from its database without
erasing.

**Deleting an orphaned ID does nothing.** Confirmed 2026-12-03: writing
`6f 0f 01 00 00 00 00 00` to d0004 left all 31 slots of `0x010f6f`
unchanged, and `numFreeSlots`, `numImages`, and the GIF list stayed the
same. The delete command apparently only acts on IDs in the database.

### Counting usable slots

Confirmed 2026-12-17. The free slot count a0006 equals 112 minus the slots
of the listed items, so it includes orphaned slots. The slots that uploads
can use are the user slots (16–127) with `Valid = 0` in option 14's table.
On 2026-12-17 a0006 read 44, the table had 8 slots with `Valid = 0`, and
the difference was the 36 orphaned slots.

Lapel reads the table over USB when the button is plugged in with a data
cable, and again after each upload while it stays plugged in. It sends
only `14` and a line ending. It keeps the count current as it adds and
deletes items, and saves it between launches. Reading the table took a few
seconds, and a Bluetooth connection made right afterward worked.

### Upload tool

`tools/beam_upload.py` implements both sequences. By default it only prints
the messages it would write. It differs from the app in one way: it skips
the app's content sync (comparing a0007 with the app's saved value and
re-reading the content list) and only checks the free slot count. Tested
with a single image and a GIF.

The free slot count (a0006) includes orphaned slots, which uploads can't
use, so the tool's check can pass when the upload will still fail. The
tool stops at the first error notification instead.

### CRC

The CRC matches the STM32's hardware CRC unit:

- Polynomial `0x04C11DB7`, initial value `0xFFFFFFFF`, no bit reflection, no
  final XOR.
- The data is padded with zero bytes to a multiple of 4 and read as
  little-endian 32-bit words, most significant bit first.

This isn't the common zlib CRC-32. Python's `zlib.crc32` gives a different
result. It equals CRC-32/MPEG-2 computed over the data with each 4-byte word
reversed, and the word `0x12345678` gives `0xDF8A8A2B`. Both checked against
the upload tool's implementation.

### Pairing

The app can pair with the button and accepts the pairing request
automatically. Neither reads nor uploads need pairing. Confirmed 2026-12-03.

### Source of the app names

The names and sequences come from decompiling the official Android app
`com.beamauthentic.beam`, version 1.8.5 (November 2019), downloaded from
APKPure because Google Play no longer lists it. APKPure publishes no hash.
The APK's SHA-256 is
`dbbdf59fe39906b5bc38b941cbc14841a6ad84c562dec9729c98355fa5215616`. It's
signed with a Google Play app signing certificate created September 20,
2017, which fits a genuine Play build. The APK and decompiled code aren't
in this repository.

## Sources

- [Nordic Semiconductor: BEAM Smart Button announcement (2018)](https://www.nordicsemi.com/Nordic-news/2018/02/BEAM-Smart-Button)
- [ABI Research teardown of the BEAM Smart Button (EP&T)](https://www.ept.ca/features/teardown-reveals-beam-smart-button-packs-it-all-in/)
- [BEAM Authentic app on the App Store](https://apps.apple.com/us/app/beam-authentic/id1213915827)
- [BEAM Authentic FAQ](https://www.beamauthentic.com/faq)
