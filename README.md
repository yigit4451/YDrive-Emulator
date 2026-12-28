# YDrive Emulator

Open-source SEGA console emulator and game library manager for iOS (iOS 26+).

## Supported Systems

| System | Core | Notes |
|---|---|---|
| SEGA Genesis / Mega Drive | PicoDrive / YD-Core (Experimental) | 3-button and 6-button controller layouts |
| SEGA CD / Mega-CD | PicoDrive / YD-Core (Experimental) | ISO, BIN/CUE, and CHD formats; requires regional BIOS (`bios_CD_U.bin`, etc.) |
| SEGA 32X | PicoDrive | 32X BIOS or high-level emulation |
| SEGA Master System | PicoDrive / YD-Core (Experimental) | 2-button controller layout |
| SEGA Game Gear | PicoDrive / YD-Core (Experimental) | 2-button controller layout |

## Features

- Native Swift 6 and SwiftUI interface
- Metal / MetalKit video rendering
- Real-time PCM audio output via `AVAudioEngine`
- Multi-touch on-screen controls with haptic feedback and `GCController` gamepad support
- Save state slots with screenshots and a built-in BIOS verification manager
- Game library with search and artwork/metadata lookup via TheGamesDB

## Installation

### AltStore Classic / SideStore

1. Open **Browse** → **Sources**, tap **+**, and add the source URL:
   ```text
   https://yigit4451.github.io/YDrive-Emulator/altstore.json
   ```
2. Alternatively, use the **Add to AltStore** button on the [YDrive AltStore Page](https://yigit4451.github.io/YDrive-Emulator/).

### Manual IPA

Download the `.ipa` from [GitHub Releases](https://github.com/yigit4451/YDrive-Emulator/releases) and sideload it using AltStore, SideStore, Sideloadly, or TrollStore.

## Building from Source

Requires macOS, Xcode 16+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cd YDrive.iOS.Native
xcodegen generate --spec project.yml
open YDrive.xcodeproj
```

## Privacy

- YDrive does not collect or transmit telemetry or personal data.
- Metadata requests to TheGamesDB send only the game title to fetch public cover art and descriptions.
- ROM and BIOS files stay locally inside the app's document sandbox.

## License

- YDrive is licensed under the [MIT License](LICENSE).
- Bundled emulation cores (PicoDrive, Genesis Plus GX) remain under their respective licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for details.

*SEGA, Genesis, Mega Drive, SEGA CD, Mega-CD, 32X, Master System, and Game Gear are trademarks of SEGA Corporation. YDrive is an independent, non-commercial open-source project and is not affiliated with or endorsed by SEGA.*
