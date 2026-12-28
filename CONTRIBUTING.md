# Contributing

Reports from other Macs and monitors help most, because Sunmill has only been run on one desk. Settings > Diagnostics > **Copy Report** collects what matters and leaves serial numbers out. [docs/CHECKLIST.md](docs/CHECKLIST.md) is a hands-on test of about fifteen minutes.

## Before a pull request

`./check.sh` has to pass. It generates the Xcode project, runs the tests and builds the release version. If you changed what people see or click, run `./check.sh --smoke` too. It opens the menu for a few seconds with pretend displays and looks for every control the way VoiceOver would.

Neither one touches your real displays. Change `project.yml`, never `Sunmill.xcodeproj`: the project file is generated and git ignores it.

If you fix something about a display you own, add it to the pretend ones in `CompatibilityEngineTests.swift`, so it stays fixed for people who can't test it.

## Seeing every state

Debug builds can run on pretend displays:

```bash
app=.build/Build/Products/Debug/Sunmill.app/Contents/MacOS/Sunmill
$app -stage panel -fixture two -appearance dark
$app -stage panel -fixture six -tools 1
$app -stage settings -fixture two
```

The other options are in `App/Sources/System/Shots.swift`. A debug build started without `-stage` controls your real displays. It keeps its desks in a folder of its own.

## Signing

Without your own signature, macOS treats every new build as a new app and asks for its permissions again. To avoid that, create `Local.xcconfig`, which git ignores:

```
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = YOURTEAMID
```

## Code from other projects

Don't copy code, text or artwork from other display apps, open source or not. Facts about how macOS or a monitor behaves are fine, with a word on where they come from.
