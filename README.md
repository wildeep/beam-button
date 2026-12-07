# beam-button

Tools for controlling a BEAM Authentic Smart Button from a Mac, without the
official app.

The BEAM Smart Button is a wearable pin with a 1.4-inch, 400×400 round AMOLED
display. It receives images, slideshows, and animated GIFs over Bluetooth Low
Energy (BLE) through a Nordic nRF52832 chip. The official iOS app (version
2.4.11, last updated 2019-10-04) no longer detects the button, and the button's
Bluetooth protocol isn't publicly documented.

This project aims to document that protocol and build a macOS app that sends
images to the button.

## Status

The protocol is mostly known, and the Python tools can upload, list, show, and
delete content. For details, see the status table in
[`docs/protocol.md`](docs/protocol.md#status).

| Stage | Status (2026-12-06) |
| --- | --- |
| List the button's services and characteristics | Done |
| Work out the image transfer protocol | Done |
| Send images, GIFs, and slideshows from Python | Done, over Bluetooth and USB |
| Build a macOS app | First version built. With a real button, it connects, lists the contents, shows items, adds and deletes images, and changes the brightness. GIF uploads and the other settings are tested only with a simulated button. See [`app/README.md`](app/README.md) |

## Requirements

- A Mac with Bluetooth LE. Development uses an M1 Mac mini.
- Python 3.9 or later.
- A BEAM Authentic Smart Button.

## Get started

1. Clone the repository, create a virtual environment, and then install the
   dependencies:

   ```bash
   git clone https://github.com/wildeep/beam-button.git
   cd beam-button
   python3 -m venv .venv
   source .venv/bin/activate
   pip install -r requirements.txt
   ```

   Each time you open a new Terminal window for this project, run
   `source .venv/bin/activate` again.

2. Close any app that's connected to the button, such as LightBlue or the BEAM
   app. The button accepts only one connection at a time.

3. Run the explorer:

   ```bash
   python3 tools/beam_explore.py
   ```

   If macOS asks whether Terminal can use Bluetooth, click **Allow**, and then
   run the command again. If the script doesn't find the button, run it with
   `--all` to list every nearby BLE device.

The script saves its output to `beam_report.txt` in the current folder. That
file is ignored by Git. To share results, copy the relevant parts into
[`docs/protocol.md`](docs/protocol.md).

## Project layout

- `app/`: Lapel, the macOS app, and LapelKit, its protocol package.
- `tools/`: Python scripts for exploring and talking to the button over
  Bluetooth and USB.
- `docs/protocol.md`: What's known about the button and its protocol.
- `docs/app-design.md`: The app's design.

## Disclaimer

This project isn't affiliated with or endorsed by BEAM Authentic. It's for
interoperability with hardware you own. Sending malformed data to the button
could leave it in a bad state, so experiment carefully.

## License

[MIT](LICENSE)
