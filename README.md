# Mac Launchpad Editor

[简体中文](README.zh-CN.md)

Did Apple remove Launchpad in macOS 26, leaving you searching for third-party alternatives? Tired of rebuilding your carefully arranged layout every time you switch launchers?

**Mac Launchpad Editor** lets you visually manage the legacy Launchpad layout still kept by macOS. Compatible third-party launchers can then reuse the same pages, folders, and app order.

> This app edits legacy layout data. It does not restore Apple's original Launchpad interface.

## Features

- Edit pages, folders, and app order on the classic 7 × 5 Launchpad grid.
- Scroll between pages, reorder whole pages, and drag apps across pages or into folders.
- Browse installed apps with their icons, names, Bundle IDs, and Finder locations.
- Identify missing apps and prevent invalid or overfilled layouts from being applied.
- Create, rename, reveal, and restore layout backups.
- English and Simplified Chinese interface with remembered language selection.
- Universal app for Apple Silicon and Intel Macs.

Requires **macOS 26 or later**.

## Download and Install

1. Open the GitHub project's **Releases** page.
2. Download `Mac-Launchpad-Editor-macOS-universal.dmg`.
3. Open the DMG and drag **Mac Launchpad Editor** onto **Applications**.
4. Open the app from Applications.
5. If macOS blocks the first launch, right-click the app, choose **Open**, and confirm once.

A ZIP version is also available on the Releases page.

## Basic Use

1. Arrange your pages, apps, and folders.
2. Review any missing apps or overfilled pages.
3. Click **Apply to Native Database**.
4. Refresh the layout in your third-party launcher.

Backups are enabled by default before writing or restoring. All layout data stays on your Mac.

## Build from Source

On macOS with Apple Command Line Tools installed:

```sh
./scripts/build-macos-app.sh
```

## License

[BSD 3-Clause](LICENSE) — modification and commercial use are allowed. Redistributions must retain the copyright notice for **LeoSu** and the license text.
