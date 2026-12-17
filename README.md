# Image Compare (macOS)

[![License: GPL-3.0](https://img.shields.io/github/license/gimletlove/imagecompare)](./LICENSE.txt)

Native macOS (Swift + AppKit) port of [Image Compare](https://github.com/gimletlove/imagecompare).

Compare two or more images side by side, or stack them and flip between them in the same spot. Zoom and pan stay in sync across all images, even at different resolutions. Build a luminance SSIM heatmap to see where two images differ: check compression artifacts, pick the best copy of an image, or review edits and upscales.

## Requirements

- macOS 14.0 (Sonoma) or newer
- Swift 5.10+ / Xcode Command Line Tools (to build from source)

Image decoding uses macOS `ImageIO`, providing native hardware-accelerated support for PNG, JPEG, HEIC, AVIF, JPEG XL, WebP, TIFF, GIF, BMP, and camera RAW formats without extra codec plugins.

## Features

- Up to 12 images side by side, in a grid, or stacked in one view
- Zoom and pan synced across all images; toggle global Pan & Zoom Sync off (`s`) or lock an individual image (`l`) to inspect independently
- Relative sync (on by default in the View menu) keeps the same part of the image in view across different resolutions
- Luminance SSIM heatmaps of two images, with PNG export
- Color-managed rendering using embedded ICC profiles (including wide-gamut displays), or Raw rendering ignoring embedded profiles
- Native macOS trackpad gestures (pinch to zoom, two-finger pan, Option/Command + scroll to zoom) and mouse wheel zoom + drag
- Open images by drag and drop, the Open dialog, Finder "Open With", Dock drop, or the command line

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `o` or `⌘O` | Open images |
| `f` | Toggle best fit / 100% zoom |
| `g` | Toggle grid / side-by-side view |
| `v` | Toggle stacked view |
| `s` | Toggle pan & zoom sync on / off |
| `Left` / `Right` | Switch the active image |
| `Return` / `Enter` | Focus the active image |
| `Escape` | Exit focus mode |
| `h` | Toggle relative sync for different resolutions |
| `l` | Toggle synchronization lock for the active image |
| `r` | Toggle Faithful (color-profile) / Raw rendering |
| `b` | Build heatmap |
| `Tab` or `⌘.` | Hide / show UI chrome (minimal floating controls) |
| `⌘C` | Copy active image path |
| `⌘W` | Close active image (or window when empty) |
| `⌘←` / `⌘→` (or `⌃←` / `⌃→`) | Move active image left / right |

## Command Line

```bash
ImageCompare --stack --zoom 100 image1.jxl image2.jxl image3.jxl
```

| Option | Action |
|---|---|
| `--stack` | Start in stacked view |
| `--zoom <percent\|fit>` | Starting zoom, for example `100` |
| `--raw` | Start with raw rendering, ignoring color profiles |
| `--sync <relative\|absolute>` | Sync zoom and pan proportionally across resolutions (default), or at the same zoom level |
| `-h`, `--help`, `-v`, `--version` | Show help or version |

## Build & Run from Source

```bash
# Build & run unit tests
swift build
swift test

# Run directly from SwiftPM
swift run ImageCompare

# Build ImageCompare.app bundle under dist/ImageCompare.app
./scripts/bundle-app.sh
open dist/ImageCompare.app

# Build Universal (arm64 + x86_64) .app, .zip, and .dmg packages
./scripts/bundle-app.sh --universal --package
```

## Acknowledgements

- Upstream Qt6 project: [gimletlove/imagecompare](https://github.com/gimletlove/imagecompare)
- Heatmaps use the vendored [rmgr::ssim](https://github.com/romigrou/ssim) library by Romain Bailly.
