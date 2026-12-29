<p align="center"><img src="docs/icon.png" width="128" alt="Sunmill icon: three faders filled to different heights with warm light"></p>
<h1 align="center">Sunmill</h1>
<p align="center">A mixing desk for your displays, in the Mac menu bar. Brightness, text size, inputs and arrangement for every screen, remembered for each desk you sit at.</p>

<p align="center">
  <a href="https://github.com/mateuszhoffman/sunmill/releases/latest"><img src="https://img.shields.io/github/v/release/mateuszhoffman/sunmill?label=download&color=2ea44f" alt="Latest release"></a>
  <a href="https://github.com/mateuszhoffman/sunmill/actions/workflows/check.yml"><img src="https://github.com/mateuszhoffman/sunmill/actions/workflows/check.yml/badge.svg" alt="Checks"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-111111?logo=apple" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/mateuszhoffman/sunmill" alt="MIT licence"></a>
</p>

![The Sunmill menu: a fader for each display, text samples while the size changes, and the light appearance](docs/panel.png)

## What it does

- **Light.** Each display has a fader, filled as high as the display is bright. The faders move together, each on its own curve, so two different monitors stay equally bright. Below the lowest backlight, the picture is dimmed further.
- **Match by eye.** One band of light runs across two real screens, through the gap between them. Drag until the join disappears, once bright and once dim, and Sunmill has its curve.
- **Text size.** While you drag, you see two samples of text, now and new, at the size they will really have on that display.
- **The monitor's own controls.** Volume, input, contrast, sharpness, color channels and color preset, sent over the cable. Only what your monitor answers to is shown.
- **Arrangement.** Refresh rate, rotation, position, mirroring, main display, and switching a display off without unplugging it.
- **Memory.** Each set of displays is a desk. Its arrangement, sizes, light and colors come back after sleep, docking or a restart. Identical monitors are told apart, and if Sunmill can't tell, it asks on the screens themselves.
- **Scenes.** Save the whole desk under a name. Recall it from the menu, a key, the Shortcuts app or the command line.
- **Cleaning Mode.** Every screen goes black and the keyboard, mouse and trackpad do nothing, so you can wipe them. After a minute without a touch the displays sleep while the Mac keeps working, which also suits a night in the same room. Press ⌘ five times to come back.
- **Shared screen.** A second screen for your audience, shown to you as a window.

A new size, refresh rate or rotation goes back by itself after 12 seconds unless you keep it. A small helper does the same if Sunmill crashes halfway. **⌃⌥⌘R brings every screen back**, bright and on, at any time.

## Present without showing your desk

![The shared screen in its window, with a password covered for the audience](docs/share.png)

Press **Share a Screen**. macOS treats what is in that window as one more display, so Teams, Zoom or a browser can share it whole while your notes stay on your own screen.

- Drag a window past the edge of your display, drop it on the picture, or use Bring a Window.
- Click the picture to work inside it. Push past an edge and the pointer comes back.
- **Hold Picture** freezes what the audience sees while you find the next file.
- **Cover Passwords and Card Numbers** reads the shared screen on your Mac and puts a plain bar over what looks private. Treat it as a safety net: a detail can show for a fraction of a second before the bar lands, and some are missed.

macOS asks for Screen Recording access to show you the picture. Sharing itself doesn't need it.

## Which displays work

| Display | Light | Other controls |
|---|---|---|
| Monitor over USB-C, DisplayPort or HDMI | Its own backlight, if it answers to DDC/CI (most do; some need it switched on in the monitor's menu) | Volume, input, contrast and colors, whatever it answers to |
| MacBook and iMac screens, Apple displays | The real backlight. The brightness keys and auto-brightness keep working | Size, rate, arrangement |
| TV or monitor that doesn't answer | Dimmed by the Mac | Size, rate, arrangement, picture |
| USB display adapter, AirPlay, Sidecar | Dimmed by the Mac | What macOS allows for it |

On Macs with an M5 Pro or A18 Pro chip, and on the built-in screen of those with an M5 Max, macOS currently ignores color changes ([Apple is aware of it](https://developer.apple.com/forums/thread/819331)). Sunmill dims those screens another way and says that warmth and tone aren't available.

**What has really been tried:** a MacBook Pro with M5 Max on macOS 27.3, with a 4K 120 Hz monitor and a small 2560 × 720 one. Everything else in the table is written from documentation and checked against [pretend displays](docs/VERIFIED.md). Reports from other Macs and monitors are the most useful help you can give.

## Install

You need a Mac with Apple silicon and macOS 26 or later.

1. Download the `.dmg` from the [latest release](https://github.com/mateuszhoffman/sunmill/releases/latest) and drag Sunmill to Applications.
2. Open it. macOS will block it the first time, because the app is not notarized by Apple.
3. Go to System Settings > Privacy & Security, scroll down and click **Open Anyway**.
4. Click the three small faders in the menu bar.

If you'd rather not trust a download that Apple hasn't checked, build it yourself.

### Build from source

You need Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/mateuszhoffman/sunmill.git
cd sunmill
./check.sh
open .build/Build/Products/Release/Sunmill.app
```

No Apple developer account is needed.

### Updates

Sunmill offers to check for updates once a day, or use **Check for Updates** in Settings > General. A new version waits as one line in the menu until you want it. Updates are signed, and Sunmill refuses one that has been changed. Because the app has no paid Apple certificate, macOS may ask for its permissions again after an update.

### Uninstall

Turn off Open at login, quit Sunmill and move it to the Trash. When it quits, your displays go back to how macOS has them. What you set on a monitor itself stays, as if you had used its buttons. Your saved desks are in `~/Library/Application Support/Sunmill`.

## Keyboard

| Key | Does |
|---|---|
| ⌃⌥⌘L | Opens the menu from any app |
| ⌃⌥⌘↑ ⌃⌥⌘↓ | All displays brighter or darker |
| ⌃⌥⌘1 to 9 | Recalls a scene |
| ⌃⌥⌘P, ⌃⌥⌘H | Shared screen, hold its picture |
| ⌃⌥⌘R | Brings every screen back |
| ↑ ↓ ← →, ⇥ | In the menu: change the selected fader, go to the next |
| ⌘S, ⌘, | In the menu: save a scene, open Settings |

Hold ⇧ for fine steps and ⌥ to move one display alone. You can change the global keys in Settings.

### The brightness keys on your keyboard

They can control external displays too, and so can the volume keys. That is off until you tick it, on the welcome screen or in Settings > General, because macOS wants the Accessibility permission for it. It works with Apple keyboards, with others that send brightness as an ordinary key, and with F14 and F15. With that permission macOS shows Sunmill every key you press. Sunmill acts on the brightness and volume keys and passes the rest on. It keeps none of them. Cleaning Mode needs the same permission, and throws every key away until you press ⌘ five times. The power button and Touch ID always work.

## Command line, links and assistants

```bash
ln -s /Applications/Sunmill.app/Contents/Helpers/sunmill /usr/local/bin/
sunmill light 40
sunmill light Dell 70
sunmill scene Evening
sunmill size Dell 2560
sunmill set Dell contrast 70
sunmill clean
sunmill rescue
```

`sunmill help` lists everything. `sunmill rescue` works even when the app isn't running.

Links such as `sunmill://scene/Evening` work as well. Any web page can open a link, so links can't switch a display off, black it out, start Cleaning Mode, mirror it or set the light below 10.

`sunmill mcp` lets an AI assistant on your Mac use Sunmill through the Model Context Protocol, over standard input and output.

## Known limits

- This is an early version, tested on one Mac. If a screen misbehaves, press ⌃⌥⌘R, and please report it.
- On M4 and M5 Macs, a 4K display gets a picture of 6720 pixels across at most, so 3840 × 2160 at double sharpness goes through a hidden screen. That doubles the work for the graphics chip, turns HDR off and lasts while Sunmill runs.
- It uses private macOS interfaces for monitor controls, switching displays off, rotation, virtual screens and Apple backlights. A macOS update can break one of them. Only that feature then goes away, and Settings > Diagnostics says which.
- For the same reason it can't go on the App Store.
- It has no TV or receiver remotes, no audio equalizer, no EDID overrides and no HDR virtual screens, and it doesn't run on Intel Macs.
- A monitor that takes no commands on an inactive input can't be brought back by ⌃⌥⌘R. Use its own buttons.

## Privacy

Sunmill has no accounts, no analytics and no telemetry. Your desks, scenes and the brightness it learns from you stay in files on your Mac. The picture of the shared screen is read on your Mac and never saved. The network is used for updates only: Sunmill asks before the first automatic check, then downloads a small file from GitHub once a day. You can turn that off in Settings.

## Security

The release build uses Apple's hardened runtime, which keeps other programs from loading code into it. The command line talks to the app over a socket that only your user can open. To report a security problem privately, use **Report a vulnerability** under the repository's Security tab.

## Contributing and credits

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to run every screen on pretend displays, and [AGENTS.md](AGENTS.md) how the app is put together. The code was written with Claude Code.

- Updates run on [Sparkle](https://sparkle-project.org).
- [DeskPad](https://github.com/Stengo/DeskPad) showed that a virtual display in a window is a good idea.
- [m1ddc](https://github.com/waydabber/m1ddc) documented how the HDMI converter in M1 and M2 Macs is addressed. [Chromium](https://source.chromium.org) lists the names of Apple's virtual display classes.
- [MonitorControl](https://github.com/MonitorControl/MonitorControl) and [Crisp](https://github.com/didriksg/Crisp) were useful reading on how macOS talks to displays.

The screenshots use pretend displays. Sunmill is an independent project, not affiliated with or endorsed by Apple, any monitor maker or any other display app. Product names belong to their owners.

[MIT licence](LICENSE)
