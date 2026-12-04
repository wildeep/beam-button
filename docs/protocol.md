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

## Advertising

| Field | Value | Status |
| --- | --- | --- |
| Device name | TBD | |
| Advertised service UUIDs | TBD | |
| Manufacturer data | TBD | |

## GATT services and characteristics

Fill this in from `tools/beam_explore.py` output.

| Service UUID | Characteristic UUID | Properties | Purpose | Status |
| --- | --- | --- | --- | --- |
| | | | | |

## Image transfer

Unknown. Questions to answer:

- Which characteristic receives image data?
- Is there a command to start or end a transfer?
- What's the image format: raw RGB pixels, JPEG, GIF, or something else?
- How is data split into chunks, and does the button acknowledge each chunk?
- Does the button require a handshake or encryption before it accepts data?

## Sources

- [Nordic Semiconductor: BEAM Smart Button announcement (2018)](https://www.nordicsemi.com/Nordic-news/2018/02/BEAM-Smart-Button)
- [ABI Research teardown of the BEAM Smart Button (EP&T)](https://www.ept.ca/features/teardown-reveals-beam-smart-button-packs-it-all-in/)
- [BEAM Authentic app on the App Store](https://apps.apple.com/us/app/beam-authentic/id1213915827)
