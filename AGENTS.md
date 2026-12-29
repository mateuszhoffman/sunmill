# Sunmill

A menu bar app that controls displays, for macOS 26 and later on Apple silicon. Swift, SwiftUI, AppKit and a little Objective-C. Sparkle, for updates, is the only dependency and the only use of the network.

- `project.yml` is the project; `Sunmill.xcodeproj` is generated. Never edit or commit it.
- Done means `./check.sh` passes: tests, a Release build without warnings, no code injection. Add `--smoke` after any change to the interface.
- Look at it: `Sunmill -stage panel|settings|seam|share|hud -fixture one|two|twins|six` in a Debug build. Options are in `App/Sources/System/Shots.swift`.

| Folder | Holds |
|---|---|
| `Packages/SunmillKit/Sources/SunmillCore` | decisions: which display is which, what to restore, when to go back. No system calls, all tested |
| `…/SunmillHardware`, `…/CSunmill` | macOS and the monitors: DDC/CI, sizes, private interfaces |
| `…/SunmillDesk` | the engine that joins the two. Runs on `FakeHardware` in tests |
| `App` | menu, settings, overlays, shared screen |
| `Tools/CLI`, `Tools/Guard` | the `sunmill` command, and the helper that restores the screens if the app dies |

## Safety
- The people who test this are looking at the displays it changes. Never leave a Mac without a visible screen.
- A size, rate, rotation or main display change goes through `tryOut`: the helper holds the way back first, and silence means no. If the helper can't start, refuse.
- The last lit display is never switched off, and a display that was switched off returns when the last lit one goes away.
- Cleaning Mode covers every screen and swallows all input. ⌘ five times, the rescue key, `sunmill rescue`, unlocking the Mac and a click that gets through all end it. Keep every one of those ways out.
- Quitting leaves no dimming, hidden screen or mirroring behind. Mirroring that Sunmill did not start is not touched.
- Tell people before running anything on real displays, and record the state first.

## Displays differ
- `MacFacts.swift` holds what is known about chips and connectors as plain rules with tests. Put new facts there, with the source.
- Monitors go quiet for seconds after a wake, report 0 to 255 and take 0 to 100, or answer with a wrong length. Never write a value read from a monitor back without knowing its scale.
- macOS looks after the light of Apple's own screens. Don't replay an old value over it.
- The app has the right to load a framework signed by someone else, because Sparkle and an app signed without a certificate share no team. Take that away and the public download crashes at launch. `check.sh` starts it with `--version` to be sure.
- Private interfaces are looked up when the app runs. A missing one takes away its feature and nothing else, and `PrivateAPI.report` names it.
- Never label dimming by the Mac as the display's own brightness.

## Rules
- This repository is public. No personal data, serial numbers or team IDs: signing goes in `Local.xcconfig`, screenshots come from `-stage`, downloads from `Tools/release.sh`.
- No code, text or artwork from other display apps, and no comparisons with them in public text.
- No polling. Everything waits for an event, apart from Sparkle's daily check.
- Never change `SUPublicEDKey`: installed copies would refuse every later update.
- Look: dark neutrals, structure over decoration, no pictures of monitors, no glow. The menu opens short and the rest is behind More.
- Links can come from any web page. `Command.parse(link:)` lists what they may do, and every refused shape has a test.
