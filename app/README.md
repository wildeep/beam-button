# Lapel

Lapel is a macOS app that manages the pictures on a BEAM Smart Button.

As of 2026-12-06, connecting, listing, showing items, adding and deleting
images and GIFs, and changing the brightness work with a real button. The other
settings haven't been tested from Lapel on a real button.

## Build and run

You need macOS 26 or later and Xcode 27. You don't need a paid Apple developer
account.

1. Open `app/Lapel.xcodeproj` in Xcode.
2. Select **Product** > **Run**.

To try the app without a button, add the launch argument
`--simulated-button` in **Product** > **Scheme** > **Edit Scheme**.

To run the protocol tests, run this command in `app/LapelKit`:

```bash
xcrun swift test
```

## Use Lapel

- **Connect:** Press either button on your BEAM, and then click **Connect**.
  The button accepts one connection at a time, so close other apps that use it.
- **Add a picture:** Select **File** > **Add to Button**, drag pictures into
  the window, or paste one. Drag the picture or press the arrow keys to
  position it, and then click **Add**. An image takes about 8 seconds. A GIF
  takes about 7 seconds for each frame, up to 24 frames.
- **Add another kind of file:** Add it the same way. If the file isn't a JPEG,
  PNG, GIF, HEIC, or TIFF picture, Lapel offers to convert a copy. The original
  file doesn't change.
  - Other pictures that macOS can read, such as WebP, AVIF, BMP, and SVG, become
    a JPEG. So does the first page of a PDF.
  - Animated pictures, such as an animated PNG, become a GIF.
  - Movies that QuickTime Player can open become a GIF without sound. Choose
    where the GIF starts and how long it is, up to 12 seconds. It has at most 24
    frames, so parts longer than 3 seconds play less smoothly.
- **Show an item:** Double-click it, or select it and press Command-Return.
- **Delete an item:** Select it, and then press Delete. You can't undo this.
- **Change the button's settings:** Click an empty area in the library. The
  settings appear in the inspector.

Lapel can preview only the pictures that it added, because pictures can't be
copied off the button.
