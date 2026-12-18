# RGL System Monitor

![RGL Open Source project banner](docs/banner.svg)

**RGL Open Source · Free tools. Real solutions.**

[Polski](README.pl.md) · [Changelog](CHANGELOG.md) · [MIT License](LICENSE)

![Swift](https://img.shields.io/badge/Swift-native-F05138) ![Apple Silicon](https://img.shields.io/badge/macOS-Apple%20Silicon-222222) ![License](https://img.shields.io/badge/license-MIT-2ea44f)

## Overview

A transparent native desktop sidebar for live Apple Silicon metrics. CPU clusters and individual cores, GPU usage/clock/temperature/power, RAM, swap, up to four local storage volumes, network transfer, battery and rolling charts.

<p align="center"><img src="docs/monitor.png" alt="Actual System Monitor rendering on Apple M4" width="340"></p>

*Actual native panel rendering on Apple M4.*

## Requirements

- Apple Silicon (arm64); Intel is not qualified.
- Intended for macOS 14 and later; qualified on M4 / macOS 27.2.1 only. Other versions and hardware still need testing.
- Xcode or Command Line Tools for source builds.
- Install macmon separately with Homebrew: brew install macmon. Tested with macmon 0.12.3. See THIRD_PARTY_NOTICES.md. No third-party binary is redistributed.

## Download & install

**[Download the macOS ARM64 app (ZIP)](downloads/RGL-System-Monitor-1.0.0-arm64.zip)** · [SHA-256 checksum](downloads/SHA256SUMS.txt) · [Validation report](docs/VALIDATION.md)

Download the app ZIP above, extract it, and move the application to ~/Applications. The app is ad-hoc signed, not notarized. macOS may require explicit approval in Privacy & Security. Only approve builds from a trusted source; never disable Gatekeeper or SIP.

## Build and install from source

If you downloaded the source archive, extract it and open Terminal in its folder; skip the clone step.

    git clone https://github.com/tyrielmm-bot/-RGL-System-Monitor.git
    cd ./-RGL-System-Monitor
    brew install macmon
    ./build.sh
    ./install.sh

Optional launch at login: ./install.sh --login (on first install). Remove with ./uninstall.sh after quitting. Existing apps and startup files are not overwritten.

## Behavior and limitations

Click-through overlay at the top-right of the primary display. Quit via Activity Monitor. Sensors depend on macmon and hardware; unsupported values are shown as dashes. GPU memory is unified memory. macmon relies on private macOS APIs; OS updates may change available metrics.

## Privacy

Local-only operation, no network uploads, credentials, or persistent telemetry. System metrics are kept in memory.

## Credits and support

Developed by RGL Open Source. Telemetry provided by [vladkens/macmon](https://github.com/vladkens/macmon), MIT.

RGL is an independent technology and retro-gaming project by Michał Marusza. I explore classic computers, modern hardware, practical macOS utilities and AI-assisted engineering.

[YouTube](https://www.youtube.com/channel/UCF1jxJh6JCfRQazdSQlh79g) · [TikTok](https://www.tiktok.com/@retrogaminglab) · [Instagram](https://www.instagram.com/retrogaminglaptop/) · [Facebook](https://facebook.com/104422655099409) · [Threads](https://www.threads.net/@retrogaminglaptop) · [X](https://x.com/LaptopRetro) · [Patronite](https://patronite.pl/retrogaminglab)

Licensed under MIT.
