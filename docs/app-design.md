# Mac app design

A native macOS app that manages what's on a BEAM Smart Button. It follows
the macOS Human Interface Guidelines (HIG) strictly: where a custom design
and a system component could both do the job, use the system component.
HIG pages were read on 2026-12-06.

Working name: **Lapel**. The name avoids the BEAM trademark and fits the
HIG's limit of 16 characters for an app name.

Status: the first version is built in `app/`. On 2026-12-06 it was tested
with the simulated button. With the real button, it connected, listed the
contents, showed another item, changed the brightness, and added and deleted an
image and a GIF. The other settings are still to be tested there; see
[Before the first run on the real button](#before-the-first-run-on-the-real-button).

| Checked with the simulated button | Not checked yet |
| --- | --- |
| Connect, list, show, delete, and refresh | Changing settings other than brightness on the real button |
| Add an image from the file picker; move it by dragging and with arrow keys | Paste, and drag and drop from Finder or Photos |
| Reduce a 40-frame GIF to 24 frames, and cancel its upload | Uploading a 24-frame GIF to the end |
| Change brightness and auto dim, and read auto dim back | VoiceOver, Reduce Motion, and Increase Contrast |
| Menus, shortcuts, toolbar customization, and light and dark appearance | Full screen and right-to-left layout |
| Close the window during an upload and cancel quitting | Choosing **Stop and Quit** |
| Offer to convert WebP, SVG, PDF, animated PNG, and MP4 files; convert and upload a WebP and part of an MP4 | Converted files on the real button; the alert for a dropped file that can't be converted |

## First version

- Connect to the button over Bluetooth.
- See everything stored on the button: images, GIFs, and slideshows.
- Add images and GIFs, with a round preview to position them.
- Choose what the button shows.
- Delete content.
- Change brightness, dimming, and auto off. See the battery level.

Later: USB uploads (faster), creating slideshows, and SOS. Not planned:
firmware updates, erasing the button, or any factory menu option.

## Main window

One resizable window: a grid of round thumbnails, with an inspector on the
trailing side. There's no sidebar, because a button holds few items and
there's only one place to go.

| Area | Design | HIG reason |
| --- | --- | --- |
| Title | "Library", with the connection state as the subtitle | Windows: don't use the app name as a title; keep it under 15 characters |
| Grid | Standard grid, with a label under each item. The item on display has a badge and the text "Showing" | Collections: use the standard grid. Accessibility: don't rely on color alone |
| Toolbar | Add, Show on Button, and the inspector toggle. Standard symbols, no custom backgrounds | Toolbars: few items, at most three groups, inspector button on the trailing edge |
| Inspector, with a selection | Larger preview, name, type, frame count, and Delete | Keeps details next to the content, without a modal window |
| Inspector, no selection | The button's battery, free space, and settings | Settings: keep task options out of the app's settings window |
| No connection | A placeholder that explains what to do: press either button on the BEAM, and then click Connect | Alerts: don't use an alert only to give information, or at launch |

Light and dark appearance, the accent color, Increase Contrast, and Reduce
Motion come from system components and colors. With Reduce Motion on, GIF
previews don't play by themselves.

## Menus

Every toolbar command is also in the menu bar. Unavailable commands are
dimmed, not hidden.

| Menu | Commands |
| --- | --- |
| Lapel | Standard items. Settings… appears only when there are app-level settings |
| File | Add to Button… (Command-O), Close |
| Edit | Standard items. Paste adds an image. Delete removes the selected item |
| View | Show or Hide Inspector, Show or Hide Toolbar, Customize Toolbar…, Enter Full Screen |
| Button | Show on Button (Command-Return), Refresh (Command-R), Connect or Disconnect (Command-K) |
| Window, Help | Standard items |

Context menus on items repeat Show on Button and Delete, without shortcuts.

## Adding content

1. Choose a file, drag files from Finder or Photos, or paste.
2. A sheet shows the picture in the button's round shape. Drag to move it
   and use a slider to zoom. The keyboard can do both.
3. Click **Add**. A placeholder appears in the grid with a progress bar and
   a Cancel button.

A GIF can have at most 24 frames on the button. For a longer one, the sheet
says so and offers to use 24 evenly spaced frames. The total duration stays
the same.

The button stores only 400×400 JPEG frames, so the app converts every file.
It adds JPEG, PNG, GIF, HEIC, and TIFF pictures without mentioning that. For
any other format, the sheet asks first: "Convert “NAME” to a JPEG?" or "…to a
GIF?", names the format, and says that the original file doesn't change. The
button is **Convert and Add**.

| File | Becomes |
| --- | --- |
| Other pictures that macOS reads, such as WebP, AVIF, BMP, and SVG | A JPEG |
| PDF | A JPEG of the first page, on white |
| Animated PNG, WebP, and similar | A GIF |
| Movie | A GIF without sound, from a part that the user chooses: 3 seconds by default, 12 at most, with 8 frames per second and 24 frames at most |

The file picker dims files that can't be converted. If one is dropped on the
window, an alert says which kinds of files work.

Canceling a GIF can leave part of the clip on the button. The app deletes
only that partial clip, by the ID it created.

## Deleting

Deleting can't be undone on the button, so an alert asks first: "Delete
“NAME” from the button?" with **Delete** and **Cancel**. An item used in a
slideshow can't be deleted until that slideshow is, and the app says why.

## Pictures the app didn't upload

Images can't be copied off the button. The app keeps a copy of each picture
it uploads, matched by content ID. Other items show a generic symbol and
the name "Image" or "GIF". Selecting Show on Button identifies them on the
real display.

## Bluetooth behavior

- **Permission:** the app first uses Bluetooth when the user clicks
  Connect, so macOS asks in context. Purpose text: "Lapel uses Bluetooth to
  find your button and send pictures to it."
- **Finding the button:** it stops advertising 6 minutes after the last
  press or connection, so the search keeps running until canceled and shows
  the hint to press a button.
- **What's showing:** poll a0001 once a second while the window is visible.
  Don't turn on a0008 notifications, because GIF slideshows stall with them
  on (see [open question 3](protocol.md#content-management)).
- **Settings:** read each value back after writing it, because the button
  ignores invalid values without an error. Warn that auto dim and auto off
  count from the last button press, so they can take effect at once.

## Safety

The rules in `CLAUDE.md` are built into the code, not left to the interface:

- All writes go through one function with a list of allowed
  characteristics and values. Everything else is refused and tested.
- Brightness accepts only 0 to 100. The erase value, `de`, can't be sent.
- a0009 and a000d are never written. c0009 is never read.
- Deletes need an explicit ID that was listed on the button, or that the
  app created itself.
- Before creating a GIF, if the clip count is 0 or less, check that entry 0
  is empty. The firmware writes there without checking.
- One operation at a time. Uploads block deletes and settings changes.
- The free-space figure can be too high, because orphaned slots count as
  free. If the button reports no room, say so and change nothing else.

## Structure

- `app/LapelKit/`: a Swift package with the protocol, image conversion, and
  transport. It has no interface code and has unit tests.
- `app/Lapel/`: the SwiftUI app.
- A simulated button, so the app can run and be tested without hardware.
  It starts only with a launch argument.

The Python tools are the reference: unit tests compare the Swift packets
with the ones that `beam_upload.py` prints.

## Building

Needs Xcode 27 and macOS 26 or later. No paid developer account:

- Signing uses "Sign to Run Locally" (ad hoc), so there's no notarization
  or App Store. Each person builds their own copy.
- App Sandbox is on, with access only to Bluetooth and to files that the
  user chooses.
- Guess: because ad hoc signatures change with each build, macOS might ask
  for Bluetooth permission again after a rebuild.

## Before the first run on the real button

1. All unit tests pass, and the app works with the simulated button.
2. Connect and list only: compare with `beam_list.py`. Done 2026-12-06: all
   IDs, types, and frame counts, the item on display, and the free-slot count
   (63) matched the last known contents.
3. With the owner's approval each time: show an item, change the
   brightness and restore it, then upload and delete a test image. Showing an
   item is done (2026-12-06): Lapel switched from 0x269ab to 0x920f66d6 and
   back, and the owner saw the display change. Brightness is done (2026-12-06):
   70 to 30 and back to 70, each read back after a refresh, and the owner saw
   the display dim. Upload and delete are done (2026-12-06): the test image
   (0xf266978f) showed the right way up. Deleting it returned the button to 8
   items and 63 free slots. A three-frame GIF (0xe7fc0107) also played in the
   right order, in Lapel's preview and on the button, and deleting it freed
   all three slots.
4. Add a file that needs the conversion offer, such as a WebP, a PDF, or a
   movie. Not done yet. With the version that has the offer, the owner added a
   photo and it looked right on the button (2026-12-06), but the photo was
   probably a JPEG or HEIC file, which Lapel adds without the offer.
