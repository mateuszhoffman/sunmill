# What was tested, and what was not

28 December 2026, versions 0.9.0 and 0.9.1. One desk: MacBook Pro with M5 Max, macOS 27.3, lid closed, a Dell U3225QE (4K, 120 Hz) above a Corsair Xeneon Edge (2560 × 720, 60 Hz). Both over USB-C.

## On real displays

Each result was read back from macOS or from the monitor, not from Sunmill. Version 0.9.0 itself was run through brightness from the command line, size, refresh rate, color profile, color mode, the monitor's own controls, black screen, virtual screens and killing the app during "Keep this size?". The other rows come from builds made earlier the same day.

| What | Result |
|---|---|
| Brightness of both monitors, from the app and the command line | The monitors report the value that was set |
| Dimming below the backlight | Works, and is gone after quitting |
| Match by eye across both screens | The band lines up across the gap, the curve is saved |
| A new size: try, ignore, keep | Goes back after 12 seconds, or stays when kept |
| Full size, 3840 × 2160 sharp at 120 Hz | Works in about 2 seconds, returns after a restart of the app |
| Refresh rate, color profile, rotation, main display | Changed and put back |
| Color mode, 10-bit to 8-bit | Switches, asks to keep it, goes back |
| Contrast and blue on the monitor | 50, 40, 50 and 140, 114, 140 |
| Warmth and contrast by the Mac | The color table changes and returns to a straight line |
| Rounded corners, black screen | One sheet over that display only, gone afterwards |
| Switching a display off and on | Works. Killing the app switches it back on |
| Virtual screen: create, off, on, remove | The real screens stay where they were |
| Shared screen: start, stop, start again | Listed by macOS as its own display, gone afterwards, real screens unmoved |
| Hold Picture | The shared display keeps the old page while the window shows the new one |
| Privacy bars on a test page | Cover a fake password and card number and nothing else. They landed 0.16 seconds after the page appeared |
| Killing the app at full size | The original desk, then a plain start |
| Killing the app during "Keep this size?" | Original size within 2.5 seconds |
| Freezing the app during "Keep this size?" | Original size after 18 seconds |
| Display sleep and wake, twice | Arrangement, sizes and brightness intact |

## Measured

| | |
|---|---|
| CPU with the menu closed | less than 0.01 seconds of work in 30 seconds, two monitors connected |
| Memory | 47 MB after two minutes, with the menu closed |
| Menu, click to first frame | about 45 ms the first time, then 15 ms, 26 ms at worst (an earlier build) |
| Sharing a still page | 0.4 % CPU, 1.2 % with the privacy bars on (an earlier build) |

The battery itself was not measured.

## On pretend displays

167 automated tests run on displays made of numbers. They cover telling displays apart, damaged save files, a wake that scrambles everything, monitors that wake late or never answer, automatic return, the light it learns, and which text counts as private.

For Macs and displays we don't own, the tests cover:

- 16 kinds of display, from a 13 inch laptop to 8K, among them ultrawides, a TV without a control channel, a projector that gives no size, a display on its side and a USB adapter. Each is lit, dimmed, resized, scrambled by a wake and put back.
- How M1 to M5 Macs name their video outputs, and how a monitor's control channel is found when the names don't match.
- Monitors that count brightness to 80 or 255, answer with a wrong length, or stay silent at first.
- Laptop screens whose light macOS changes by itself, and laptops whose last monitor is unplugged, also while asleep.
- A dock that can't carry the usual size, and Macs where macOS ignores color changes.

A test with pretend displays shows that Sunmill makes the right decision. It can't show that a real monitor obeys.

## Not tested

- Any Mac other than this one, any macOS other than 27.3, and Apple's own external displays.
- HDMI on M1 and M2 Macs, docks, USB display adapters, AirPlay and Sidecar.
- Going brighter than the normal maximum, because neither monitor offered HDR.
- Putting the whole Mac to sleep, pulling a cable, opening the lid.
- Two identical monitors on a real desk.
- Switching inputs, standby, and mirroring between two real displays.
- The global keys and the Shortcuts actions. The build registers them. The brightness keys were only checked with made-up key presses handed to the app, in both forms a keyboard sends them.
- A real Teams or Zoom meeting. A second program listed and captured the shared display, which is what those apps do.
- Bring a Window, and choosing a window for a live picture.
- Cleaning Mode on real screens and a real keyboard, and whether the Mac keeps working overnight with the lid closed. Its keys were only checked with made-up presses.
- The learned light over real days.
- VoiceOver by ear. Labels and values were read through the accessibility interface.
- An update from one published version to the next. There is only one so far.

[CHECKLIST.md](CHECKLIST.md) covers most of this list in about fifteen minutes.

## Known limits

- Full size turns HDR off, doubles the graphics work, and lasts only while Sunmill runs. Rotated displays and built-in screens don't offer it.
- macOS keeps a small color profile file for each virtual screen it has seen, in `/Library/ColorSync/Profiles/Displays`. Sunmill can't remove it without an administrator password.
- The privacy bars can arrive a moment late, and miss a password that is on a different line from its label.
- A monitor that takes no commands on an inactive input can't be brought back by ⌃⌥⌘R. Use its own buttons.
