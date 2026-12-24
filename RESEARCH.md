# Power control of the HyperX Cloud Flight (USB 0951:16c4)

Date: 2026-12-24. The sources are public code and web pages. Many web pages were available only as search extracts. **Nothing here was tested on the headset.**

## Answers

| Question | Answer | Confidence |
|---|---|---|
| Turn on from the Mac | No method found. The radio is probably off when the headset is off, so the dongle cannot reach it. | Medium-high |
| Turn off with a command | No published command. An unknown firmware command is possible. | High that none is published |
| Set the inactivity timer | No published command for this model. | Medium-high |
| Turn off with silence | Yes. The headset has an automatic shut-off when it detects no playback audio. | High for the function, low for the delay |
| Turn off with loss of the dongle signal | Probably. The firmware has a separate signal-lost timer. | Medium |

## Evidence

- [HeadsetControl](https://github.com/Sapd/HeadsetControl/blob/master/lib/devices/hyperx_cloud_flight.hpp) sends only the battery query `21 ff 05`.
- [HyperHeadset](https://github.com/LennardKittner/HyperHeadset/blob/main/src/devices/cloud_flight_wireless.rs) returns no auto-shutdown command for this model.
- A [capture of the vendor Windows app](https://github.com/alex-bakaldin/hyperx-cloud-flight-wireless/tree/HEAD/dumps) contains only the battery query in report 0x21. The capture is from the related dongle 0951:1723.
- The headset sends `64 01` when it turns on and `64 03` when it turns off ([source](https://github.com/srn/hyperx-cloud-flight-wireless/blob/master/index.js)). These are events, not commands.
- HyperX [firmware notes](https://supportcenter.hyperx.com/articles/cloud-flight/cloud-flight-firmware-update/68d6e91d1498c079f6b9b811) name "playback audio activity detection for auto shut off".
- Inactivity delay: [HyperX](https://x.com/HyperX/status/1116073271957626881) says 30 minutes. A buyer review says 20 minutes.
- Signal-lost delay: [this tool](https://github.com/UDPSendToFailed/hyperx_cloud_flight_toolbox) reads and changes it (1 to 255 seconds, or never). Its window preselects 180 seconds. The factory value is not confirmed.

## Decisions

- **Built:** "Let headset turn off". It stops the keep-awake tone and moves the sound to the built-in speakers.
- **Rejected: timer commands of other HyperX models.** Their effect on this model is unknown.
- **Rejected: writes to report 0xFF.** It probably gives access to the chip memory. A bad write can damage the dongle.
- **Rejected: change the signal-lost timer.** It rewrites the headset firmware.
- **Rejected: cut the dongle power in software.** macOS needs root or a special entitlement, and most ports cannot switch power.

## Tests to do on the Mac

1. Select **Let headset turn off**. Measure the time until the headset turns off.
2. Turn the headset on. Make sure that the sound goes back to it.
3. Turn the headset on and unplug the dongle. Measure the time until the headset turns off.

If test 3 is much faster than test 1, a USB hub with switched ports (see [uhubctl](https://github.com/mvp/uhubctl)) can give a faster power-off from the app.
