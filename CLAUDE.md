# beam-button

Reverse-engineering a BEAM Authentic Smart Button so a Mac app can send it
images without the official app, which no longer works. Read
`docs/protocol.md` first: it holds everything learned so far. Update it
whenever you confirm or rule out something, and mark each entry as
confirmed or a guess. Keep its Status table, Progress log, and Open
questions and planned tests list current: add new questions as they come
up, and move answered ones into the matching section.

## Hardware access

The button is a real, irreplaceable device connected to this Mac. Two ways in:

- **USB serial** (needs a data cable): STM32F469, `/dev/cu.usbmodem*`. Use
  `tools/beam_serial.py`. Sending `help` prints a factory test menu.
- **Bluetooth LE**: nRF52832, name `BEAM_xxxxxx`. Use `tools/beam_explore.py`
  and `tools/beam_char.py`. `tools/beam_upload.py` uploads images; it only
  prints its plan unless given `--send`. Only one connection at a time.

  Claude's own shell can't use Bluetooth: Python crashes with SIGABRT
  (exit code 134) because macOS blocks it. Bluetooth tools work from the
  macOS Terminal app, and from the Claude app's Terminal panel or `!`
  commands once the user approves the macOS Bluetooth prompt for the
  Claude app. Ask the user to run Bluetooth commands and paste the output.
  Serial tools work from Claude's shell.

Activate the virtual environment before running tools:
`source .venv/bin/activate`.

## Safety rules

Never do these without the user's explicit approval in the current session:

- Factory menu options **1** (Enter MAC Address), **11** (Enter DSN), **12**
  (Enter PSN): overwrite identity data.
- Factory menu option **7** (Erase User Images).
- Factory menu option **13** (Set Brightness) with any value other than 0
  to 100: the firmware also accepts 222, the erase value.
- Factory menu option **8** (Transition to DFU Mode): firmware-update mode,
  exit method unknown.
- Hidden factory menu options **96**, **97**, and **98**: they reset or
  rewrite the factory and settings databases, and 96 and 97 restart the
  button. They don't appear in the menu.
- Any write to Bluetooth service `5cee0000-f17a-43c4-b4c6-1771fca1bc8f`:
  the image upload channel. A bad upload might corrupt stored content.
- Any write to `a0002` (brightness) other than an ordinary brightness value:
  the app erases the button by writing `de` there.
- Any write to `a0009` (`bd` resets pairing), or to `b0004`, `c0004`, or
  `d0004` (each deletes content).
- Any write to `a000d`: `be` shuts the radio down, and the way back is
  unknown.
- Any Bluetooth write before reading and recording the current value, so it
  can be restored.
- Holding both buttons while the button starts up on USB power: the
  firmware treats it like option 8 and probably enters DFU mode.
- Sending any USB serial data that starts with byte `07`: the firmware
  treats it as a desktop-app packet. Command 7 deletes content, 13 erases
  the button, and 31 probably enters DFU mode.

Also:

- Don't read Bluetooth characteristic `38bb0009`. Reading it disconnects the
  button.
- The factory menu reads whole lines, so send each option number with its
  line ending. Digits sent without one stay in the buffer.
- Prefer read-only experiments. When unsure whether something is
  read-only, ask.

## Conventions

- Python 3 with `bleak` and `pyserial` (see `requirements.txt`).
- Local output files (`beam_report.txt`, `serial_log.txt`) are gitignored.
  Copy findings into `docs/protocol.md` instead, without device serial
  numbers.
- Commit findings and tool changes in small commits with clear messages.
