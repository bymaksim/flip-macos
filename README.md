<p align="center"><img src="Docs/Media/banner.jpg" width="100%" alt="FLIP. — Convert files without breaking your flow."></p>

<p align="center">
  <a href="https://github.com/bymaksim/flip-macos/releases/download/v1.0.0/FLIP-1.0.0-arm64.zip"><img src="Docs/Media/download.png" width="218" alt="Download FLIP 1.0.0 for Apple Silicon"></a><br>
  macOS 15+ · Apple Silicon · <a href="README.ru.md">Русский</a>
</p>

**Convert files without breaking your flow.** FLIP. is a lightweight native macOS utility that brings file conversion and compression directly to your drag & drop workflow. Free. Private. Open source.

Drag a file from Finder, pause briefly, then drop it on a sector. Move past the ring to continue the original drag. Press **⇧** in the centre for more actions. FLIP. lives in the menu bar and processes files locally. Converted files and archives are saved beside the source by default, with a unique name. The optional **Move to Trash** sector uses the macOS Trash.

<p><img src="Docs/Media/convert.jpg" width="100%" alt="Native Liquid Glass conversion ring with six separate sectors"><br>
<img src="Docs/Media/archive.jpg" width="100%" alt="Native Liquid Glass archive ring with ZIP highlighted"></p>

The screenshots show the production SwiftUI ring captured on macOS 26 with example files in a capture harness. macOS 15 uses the compatible glass material.

## Formats

| Input | Available outputs |
| --- | --- |
| Images | PNG, JPEG, HEIC, TIFF, BMP, PDF. WebP appears only if macOS provides a WebP encoder. |
| Video | MP4, MOV, and M4A audio extraction when the video has an exportable audio track. |
| Audio | M4A, WAV, AIFF, CAF, depending on the source. |
| Files and folders | ZIP, 7z, TAR, TAR.GZ where the system archiver supports writing them. RAR is unavailable. |

The ring offers only compatible actions and uses the intersection of those actions for a batch. WebP encoding was unavailable on the macOS 26 system used for this release.

## Installation and system limits

Extract the ZIP and move **FLIP.app** to **Applications**. This build is **ad-hoc signed and not notarized by Apple**. Gatekeeper may block the downloaded build. If you trust this release, follow [Apple’s instructions for opening an app from an unidentified developer](https://support.apple.com/guide/mac-help/open-an-app-by-overriding-security-settings-mh40616/mac), or build locally with `sh build.sh` using the macOS 26 SDK.

macOS provides no reliable public notification for the start of every external drag. FLIP. opens automatically when it can read fresh file metadata from the system drag pasteboard. If it cannot, press **⌃⌥⇧** while dragging and pause briefly. If metadata is unavailable, the fallback ring offers archive actions only.

[MIT License](LICENSE) · [Releases](https://github.com/bymaksim/flip-macos/releases) · [bymaksim](https://github.com/bymaksim)
