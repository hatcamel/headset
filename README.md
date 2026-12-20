# HeadsetBattery

Minimal macOS menu-bar + widget app that shows the battery level of a HyperX (or other `headsetcontrol`-supported) headset.

## Requirements

- macOS 14+
- [headsetcontrol](https://github.com/Sapd/HeadsetControl) installed (`brew install headsetcontrol`)

## Build (on your Mac)

```bash
brew install xcodegen
xcodegen
xcodebuild -project HeadsetBattery.xcodeproj \
  -scheme HeadsetBattery \
  -configuration Release \
  -derivedDataPath build
open build/Build/Products/Release/HeadsetBattery.app
```

Or just open the generated `.xcodeproj` in Xcode and press Run.

## Install

1. Copy `HeadsetBattery.app` to `/Applications`
2. Launch it once (menu-bar icon appears)
3. Add the **Headset battery** widget from Notification Center / Desktop widgets if you want it

The first launch auto-registers the widget via `pluginkit`.

## Icons

- Menu bar + widget use the custom SVGs in `SharedAssets.xcassets`
  - `headphones` – normal / off
  - `headphones-charging` – charging

## Shared state

The app writes `/Users/Shared/headset.txt` so the sandboxed widget can read the current status without extra permissions.
