<p align="center"><img src="Assets/AppIcon.png" width="88" alt="LivePhoto Studio icon"></p>

<h1 align="center">实况工坊 · LivePhoto Studio</h1>

<p align="center">Native macOS video-to-Live-Photo and GIF tool</p>

<p align="center"><a href="https://github.com/latter404/LivePhotoStudio/releases/latest">Download</a> · <a href="README.md">简体中文</a> · <a href="RELEASE_NOTES.md">Release notes</a> · <a href="https://github.com/latter404/LivePhotoStudio/issues">Report an issue</a></p>

**macOS 14+ · Apple silicon / Intel · English / Simplified Chinese · MIT licensed**

LivePhoto Studio is a native macOS app for turning video clips into Live Photos or GIFs. Processing runs completely offline on your Mac by default, with no separate FFmpeg, Python, Homebrew, or Xcode installation required at runtime.

## Feature screenshots

![LivePhoto Studio editor with video preview, timeline selection, and output settings](Assets/editor-1.8.0.png)

![LivePhoto Studio custom output settings with resolution, frame rate, codec, and HEIC/JPEG cover options](Assets/output-1.8.0.png)

![LivePhoto Studio GIF output settings and size estimate](Assets/output-gif-1.8.0.png)

![LivePhoto Studio processed list with type filter, multi-selection, preview, and batch actions](Assets/processed-1.8.0.png)

![LivePhoto Studio Live Photo collage with stacked clips and audio selection](Assets/collage-1.8.0.png)

## Features

- **Video to Live Photo or GIF:** Trim on the timeline with live drag timestamps, pick a video frame or import an external `JPG / HEIC / PNG` as the Live Photo cover (preserving original EXIF orientation and HDR Gain Maps), and cancel long exports with live progress and completion feedback.
- **Three-second default and custom duration:** Output defaults to at most three seconds; drag either selection edge for a custom duration.
- **Speed and GIF optimization:** Choose `0.25×`, `0.5×`, `1×`, `1.5×`, `2×`, or `4×` speed. GIF export shows a size estimate beforehand and uses sequential decoding with inter-frame dirty-rect compression.
- **Crop, rotate, watermark, and mute:** Common landscape/portrait aspect ratios, freeform crop, 90° left/right rotation without black borders, text or image watermarks (resizable, adjustable opacity, draggable), and one-click mute.
- **Full-chain HDR and HEIC covers:** Copies encoded video without re-encoding when no visual edit is needed. Custom output supports 480p–8K, 24/25/30/50/60 fps, and H.264/HEVC. For HLG/PQ HDR sources, HEVC paths (including crop, speed, watermarks, and Live Photo collages) preserve 10-bit HDR video and embed an HDR Gain Map in both `.JPG` and `.HEIC` covers.
- **Continuous creation and batch delivery:** Process multiple clips, filter by type (All / Live / GIF) in **Processed**, navigate with `↑/↓`, drag items directly out to Finder/apps or copy GIFs, and batch export, add to Photos, AirDrop, reveal in Finder, or manage local storage.
- **Live Photo collage:** Combine 2–9 Live Photos with a vertical default layout for distinct clips, drag-to-reorder tiles, per-tile audio selection or full mute, and full Live Photo pairing (generated collages are excluded from being nested into new collages).
- **Mac integration:** Drag and drop, a top-level Finder context-menu action, keyboard shortcuts (`Space` play/pause, `←/→` nudge cover, `⌘[` / `⌘]` rotate, `⌘E` export, `⌘O` open), first-use guide, English/Simplified Chinese UI, and light/dark appearance.

## Download and install

1. Open [Latest Release](https://github.com/latter404/LivePhotoStudio/releases/latest) and download `LivePhotoStudio-x.y.z-macOS.zip`.
2. Extract it and drag **实况工坊.app** (displayed as **LivePhoto Studio** on English macOS) into **Applications**. Quit the previous version before updating.
3. **First-launch security prompt:** Release builds are currently ad-hoc signed rather than Apple Developer ID notarized, so macOS may block the app on first launch. Allow it using either method:
   - **System Settings:** Try opening the app once, then go to **System Settings → Privacy & Security**, scroll down to **Security**, click **Open Anyway**, and authenticate.
   - **Terminal:**
     ```sh
     xattr -dr com.apple.quarantine /Applications/实况工坊.app
     ```

## Usage

Drop in a video, click the drop area, or press `⌘O`. Adjust editing and output settings on the right, then click **Process**. For multiple clips or collages, open **Processed** for batch actions.

| Goal | Action |
| --- | --- |
| Save to Photos | **Add to Photos** |
| Send to iPhone / other devices | **AirDrop** |
| Save to a local folder | **Export**: paired `JPG`/`HEIC` + `MOV` for Live Photos, `.gif` for GIFs |

Exported files are written directly into the chosen folder without per-item subfolders or overwriting existing files. Enable **LivePhoto Studio Finder** in **System Settings → General → Login Items & Extensions → Finder Extensions** to use the Finder context menu.

## Quality, privacy, and output notes

- **Passthrough vs. re-encoding:** When there is no crop, watermark, speed change, or custom output override, compatible source video is copied without re-encoding. A 90° rotation alone uses orientation metadata and adds no black borders.
- **HDR support:** For HLG/PQ HDR sources, passthrough and HEVC re-encoding (including crop, speed, watermarks, and Live Photo collages) preserve 10-bit HDR video and write an HDR Gain Map into `.JPG` and `.HEIC` covers on macOS 15+ (10-bit HDR `.HEIC` on macOS 14). H.264 and GIF exports output SDR.
- **GIF notes:** GIFs are limited to 256 colors with no audio. High-resolution original-size GIFs can be large; use **Custom** to lower resolution or frame rate when needed.
- **Live Photo pairing:** A Live Photo pairs a still image (`JPG`/`HEIC`) with a `MOV` clip. Keep both files together; standard file viewers may not display a `LIVE` badge.
- **Local privacy:** All decoding, transcoding, and packaging stay local with no network upload. Outputs leave the app only when you explicitly choose **Add to Photos**, **AirDrop**, or **Export**.

## Languages and appearance

| Setting | Options |
| --- | --- |
| Interface language | Follow System, Simplified Chinese, English |
| Appearance | Follow System, Light, Dark |

Change these anytime from the **Settings** menu, or reopen the walkthrough via **Settings → Show Guide**.

## License and third-party notices

Author: [latter404](https://github.com/latter404). Source code is distributed under the [MIT License](LICENSE).

- [Revive](https://github.com/Ed3110/Revive): portions of conversion, verification, and test code are based on or adapted from this project; its MIT copyright and license are preserved.
- [makelive](https://github.com/RhetTbull/makelive): reference for Live Photo sharing packages; its MIT copyright and license are preserved.

See [Third-party notices](Licenses/THIRD_PARTY_NOTICES.txt) for pinned references and reuse scope. Complete license texts are also available inside the app under **About → Open-source Licenses**. Apple system frameworks, SF Symbols, product names, and the app icon are not relicensed under this project's MIT notice.

## Build from source

Building requires full Xcode, the macOS SDK, and Python 3 (used only to assemble and validate the app bundle, not at runtime):

```sh
zsh build.sh
swift test
```

Tests live in [Tests/LivePhotoStudioTests](Tests/LivePhotoStudioTests).
