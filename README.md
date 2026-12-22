# TrimShot

Native macOS screenshot app (Swift, SwiftUI + AppKit, ScreenCaptureKit, Vision), inspired by CleanShot X.
Liquid Glass design — **macOS 26 or later**.

## Build & run

```bash
make run        # build/TrimShot.app (release), signed, then launched
make debug      # debug build
swift test      # unit tests (stitching, mosaic, OCR highlight, crop/export, compression,
                # smart zooms, cursor smoothing, trim, coordinate mapping)
```

The script signs with your Apple Development identity when one exists, so the
Screen Recording permission survives rebuilds. TrimShot lives in the menu bar (camera icon).

## Shortcuts

| Action | Shortcut |
|---|---|
| Capture area | ⌥⇧4 |
| Capture window | ⌥⇧5 |
| Capture fullscreen | ⌥⇧3 |
| Scrolling capture | ⌥⇧6 |
| Capture text (copies the text, or a QR code’s link) | ⌥⇧2 |
| Record screen (press again to stop) | ⌥⇧7 |

Every shortcut can be changed in **Settings → Shortcuts** (click it, press the new keys). Esc cancels any capture.
The **Use ⌘⇧3 / ⌘⇧4 / ⌘⇧5 for TrimShot** switch turns off the macOS screenshot shortcuts and assigns them to
TrimShot (fullscreen / area / window); switching it off gives them back to macOS.

## Features

- **Captures**: area (frozen screen + crosshair), window (hover highlight, transparent corners),
  fullscreen, **scrolling capture** vertical/horizontal (manual or auto-scroll, sticky header/footer detection).
- **Quick Access overlay**: a compact card in the bottom-left corner. Hover → **Copy** / **Save** (to the configured
  folder, Downloads by default), close, pin to screen, annotate, copy text; clicking the image opens the editor and
  the thumbnail can be dragged into another app. A capture you haven't copied or saved is saved to your folder
  before its card closes on its own (auto-close, or more than five cards).
- **Editor**: native toolbar — tools (Crop, Select, Rectangle, Filled Rectangle, Ellipse, Line, Arrow, Text,
  **Pixelate** (irreversible: averaged cells + random noise), Spotlight, Step Counter, Pen, **Highlight Text** snapped
  to text lines) · Undo/Redo · Copy, Pin · **Done ▾** (Done = save to the folder and close; ▾ = Export… or save and
  keep editing). Every command is also in the menu bar (Capture, Image, Tools, View). Closing with unsaved changes asks
  first. Resize handles, zoom (pinch, View menu) and pan.
- **Crop**: a classic crop frame over the whole image — drag its edges or corners, drag inside to move it;
  Apply / Cancel in the toolbar (Return / Esc); picking another tool (or Copy / Done) applies it.
- **Inspector** (⌥⌘I): options of the active tool or the selected annotation (color, line width, text size and style,
  crop size) and **Compress** (8-bit palette PNG: lossless when ≤ 256 colors, otherwise median-cut quantization;
  typically −65 to −77 %). The status bar at the bottom shows zoom and file size.
- **Formats**: PNG, JPEG or lossless WebP (about a quarter smaller than PNG), set in Settings › Screenshot.
  Compress screenshots there to save every PNG with the 8-bit palette automatically.
- **Smart copy**: area capture → QR code link copied, otherwise all the visible text.
- **Screen recording** (⌥⇧7): drag an area, click to record the whole screen, or press Space to pick a window.
  A countdown of 3, 5 or 10 seconds (or none) comes first. A Liquid Glass bar shows the timer with Pause and Stop,
  and the menu bar icon turns into a Stop button with the elapsed time. The bar, the camera bubble and TrimShot's
  other windows never appear in the video.
- **Audio**: system audio, microphone, both or none (Settings › Recording).
- **What gets saved**: nothing lands in your recordings folder until you ask. Export writes only the video; Save
  Project… (⌘S) writes a `.trimshot` file you can double-click later to keep editing. Finder shows it as one file; inside
  are the raw video without cursor (`raw.mov`), the camera (`webcam.mov`), the timed pointer, click and key events
  (`events.json`) and your edits (`project.json`). Cursor, clicks, zooms, camera and keys are drawn at preview and export
  time, so every effect stays editable. Until it is saved, a recording lives in `~/Library/Application Support/TrimShot`;
  closing it without saving or exporting asks first. Reopen a project with File › Open Recording… (⌥⌘O), which also
  opens recording folders from earlier versions.
- **File names**: screenshots and recordings are named from a template you set in Settings (`{date}`, `{time}`,
  `{year}`, `{month}`, `{day}`, `{hour}`, `{minute}`, `{second}`), with a live example.
- **Recording editor**: opens when you stop.
  - Smart zooms made from your clicks and typing, on their own track: drag to move, drag the edges to resize,
    double-click or Add Zoom to add one, Delete to remove, Smart Zoom to start over. Each zoom has an amount and
    either follows the cursor or looks at a point you pick with Edit Position….
  - Blurred or pixelated areas to hide private content, as many as you need, even at the same time. Draw each one
    on a frame of the video, and turn on Follow content to make it move with what it hides.
  - Trim the start and the end with the handles under the preview.
  - Background gradient or colour, padding, rounded corners, shadow. Turn off Show background to let the video fill
    the frame: rounded corners stay transparent in MOV and GIF.
  - Redrawn cursor with smoothed movement, adjustable size and opacity, and a circle on every click.
  - Camera as a bubble or a rectangle in a corner, with size control.
  - Keys you press, all of them or shortcuts only, with adjustable position, size and opacity.
  - Space plays and pauses, ← and → step one frame, Delete removes the selected zoom or blur.
  - Export to MP4 (H.264), MOV (HEVC) or GIF: Export (⌘E) writes to your recordings folder, Copy puts the file on the
    clipboard, Export Video… (⇧⌘S) asks where. Save Project… can export the video next to the project in the same
    step. Format and compression sit at the top left of the editor, and their defaults are in Settings › Recording.
  - Compression: None keeps the highest quality; Balanced re-encodes at 30 fps with a lighter bit rate; Strong also
    scales down to 1920 pixels. GIFs get smaller and use fewer frames per second.
- **Updates**: Settings › General compares your version with the one on the `main` branch on GitHub and says
  whether TrimShot is up to date. Update opens the project on GitHub, Check for Updates checks again. TrimShot checks
  once a day on its own, which can be turned off. Also in the app menu.
- **Languages**: English and French.

## Permissions

- **Screen Recording**: required (System Settings → Privacy & Security).
- **Accessibility**: only for auto-scroll in scrolling capture.
- **Microphone**, **Camera** and **Input Monitoring** (for keystrokes) are optional. TrimShot asks for each one only
  when you turn on the matching option in Settings › Recording. Without it, the option stays off with a link to
  System Settings, and recording works without it. Keys typed in password fields are never recorded.
