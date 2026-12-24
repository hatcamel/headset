# HeadsetBattery

A macOS menu bar app and widget that show the battery of a wireless headset. It is made for the HyperX Cloud Flight Wireless. Other headsets that report their battery to [headsetcontrol](https://github.com/Sapd/HeadsetControl) should also work.

## Requirements

- macOS 14 or later
- headsetcontrol: `brew install sapd/headsetcontrol/headsetcontrol`
- To build: Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not necessary.

## Build and install

```bash
./build.sh install
```

This builds the app, replaces `/Applications/HeadsetBattery.app`, and starts it. `./build.sh` only builds, and `./build.sh test` runs the tests. To add the widget, right-click the desktop and select **Edit Widgets**.

## Features

- Battery level, charge state, and estimated time left
- History chart for 24 hours or 7 days
- Low battery alert and charged alert
- Small and medium widgets
- Option to keep the headset on, always or while charging
- **Let headset turn off**: stops the sound to the headset, so that it turns itself off
- Launch at login, and an option to hide the percentage

| Menu bar icon | Meaning |
|---|---|
| Headphones and % | Headset on |
| Headphones with bolt | Charging |
| Dim with a slash | Headset off |
| Dim with "!" | No dongle, or a read problem |

## How it works

- The app runs `headsetcontrol -b -o json` at the interval that you select. It checks every 30 seconds while charging, and at most once a minute while the headset is off.
- One failed read keeps the last level. The app shows the problem after a second failure.
- The Cloud Flight estimates its level from voltage and reports charging late. The app reads a sustained rise (two or more increases, 3% or more in total) as charging, and shows the level from before the charge. This ends when the level falls 2%, after 20 minutes with no new high, or when the headset reports that charging ended.
- The headset sends no data while it is off. The chart shows this time as a dotted line. The line is green if the level is higher after it, or if the headset was charging when it turned off.
- The headset turns itself off when no audio plays. To keep it on, the app plays a 20 Hz tone at -60 dB to the headset only. This also keeps the Mac awake, so **While charging** stops after 4 hours.
- There is no known command to turn the headset on or off from the Mac (see [RESEARCH.md](RESEARCH.md)). **Let headset turn off** stops the tone and moves the sound to the built-in speakers. The headset then turns off after its own delay. When the headset is on again, the sound goes back to it.
- The time left uses the drain since the last charge. It needs a drop of 3% or more in 30 minutes or more. Time at 100% does not count, because the headset reports 100% for a long time after a charge.
- `/Users/Shared/headset-battery.json` holds the current state for the sandboxed widget. The widget shows **Not updated** when this data is more than 30 minutes old.
- `~/Library/Application Support/HeadsetBattery/history.json` holds the last 7 days.
