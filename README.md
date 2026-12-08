# TrimShot

Native macOS screenshot app (Swift, SwiftUI + AppKit, ScreenCaptureKit, Vision), inspired by CleanShot X.
Liquid Glass design — **macOS 26 or later**.

## Build & run

```bash
make run        # build/TrimShot.app (release), signed, then launched
make debug      # debug build
swift test      # unit tests (stitching, mosaic, OCR highlight, crop/export, compression)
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
- **Smart copy**: area capture → QR code link copied, otherwise all the visible text.
- **Screen recording**: planned (not shown in menus yet).

## Permissions

- **Screen Recording**: required (System Settings → Privacy & Security).
- **Accessibility**: only for auto-scroll in scrolling capture.
