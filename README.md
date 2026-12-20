# HeadsetBattery

macOS menu-bar + widget app for the HyperX Cloud Flight Wireless. It shows battery percentage, charge state, and last-check time.

## Requirements

- macOS 14+
- [headsetcontrol](https://github.com/Sapd/HeadsetControl) installed (`brew install sapd/headsetcontrol/headsetcontrol`)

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

## Battery polling and shared state

The app checks the headset every minute by default; polling can be set to 30 seconds, 1, 5, or 15 minutes. It temporarily checks every 30 seconds while charging is likely, then returns to the selected interval. When the headset reports off, checks are never more frequent than once every five minutes. Each check invokes one `headsetcontrol` battery query; querying could wake the headset or dongle on some setups, so the default avoids continuous polling. The actual battery impact is device-dependent. A manual **Check now** action is available in the menu.

The Cloud Flight estimates its battery percentage from voltage and may not report charging until the voltage crosses its charging threshold. The app detects a sustained rising percentage trend, switches to charging, and holds the last stable level rather than showing the charge ramp as real percentage progress. The status returns to battery level after the readings start falling or the headset explicitly clears its charging state.

The app writes `/Users/Shared/headset-battery.json` so the sandboxed widget can display the latest state and timestamp.
