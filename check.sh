#!/bin/zsh
# Everything that can be proven without touching a real display: the project generates, the tests pass, Release builds clean.
# --smoke also opens the panel for a moment, with invented displays, and looks for every control the way VoiceOver would.
set -e -o pipefail
cd "${0:a:h}"
command -v xcodegen >/dev/null || { echo "xcodegen is missing: brew install xcodegen"; exit 1; }
xcodegen generate -q
echo "Tests"; log=$(mktemp); swift test --package-path Packages/SunmillKit >$log 2>&1 || { grep -E "Test run|✘|error:" $log; echo "Tests failed, full log: $log"; exit 1; }
grep -E "Test run" $log || { echo "The tests did not run"; exit 1; }
echo "Release build"
log=$(mktemp); xcodebuild -project Sunmill.xcodeproj -scheme Sunmill -configuration Release -derivedDataPath .build build >$log 2>&1 || { grep -E "error:" $log | sort -u; echo "Build failed, full log: $log"; exit 1; }
w=$( (grep -E "\.swift:[0-9]+:[0-9]+: warning:" $log || true) | sort -u | wc -l | tr -d ' ')
app=.build/Build/Products/Release/Sunmill.app
codesign --verify --deep --strict $app
[ -x $app/Contents/Helpers/sunmill ] && [ -x $app/Contents/Helpers/sunmill-guard ]
# Any program could load code into a build that allows this.
for b in $app $app/Contents/Helpers/sunmill $app/Contents/Helpers/sunmill-guard; do
  rights=$(codesign -d --entitlements - $b 2>/dev/null); [[ "$rights" != *get-task-allow* && "$rights" != *allow-dyld* ]] || { echo "$b would accept injected code"; exit 1; }
done
# Signed without a certificate, as the public download is, the app must still be allowed to load Sparkle.
public=$(mktemp -d)/Sunmill.app; cp -R $app $public; codesign -d --entitlements $public.rights --xml $app 2>/dev/null; [ -s $public.rights ] || echo '<?xml version="1.0"?><plist version="1.0"><dict/></plist>' >$public.rights
codesign --force --deep --options runtime --sign - $public 2>/dev/null; codesign --force --options runtime --entitlements $public.rights --sign - $public 2>/dev/null
[ -n "$($public/Contents/MacOS/Sunmill --version 2>&1 | grep -E '^[0-9.]+$')" ] || { echo "The finished app does not start"; exit 1; }
# Sunmill promises that only Sparkle, for updates, uses the network.
if nm -u $app/Contents/MacOS/Sunmill | grep -qE "NSURLSession|URLSession|nw_connection"; then echo "Something uses the network"; exit 1; fi
echo "Built $app, $w warnings"
[ "$w" = 0 ]
[ "$1" = --smoke ] || exit 0

echo "Smoke: every control is in the panel"
xcodebuild -project Sunmill.xcodeproj -scheme Sunmill -configuration Debug -derivedDataPath .build build >$log 2>&1 || { grep -E "error:" $log | sort -u; exit 1; }
# What VoiceOver finds in the panel, opened with these options.
walk() {
  local out=$(mktemp) me; .build/Build/Products/Debug/Sunmill.app/Contents/MacOS/Sunmill -ApplePersistenceIgnoreState YES -welcomed YES "$@" >$out 2>&1 &
  me=$!; for i in {1..60}; do grep -q "SHOT done" $out && break; sleep 0.25; done; kill $me 2>/dev/null; wait $me 2>/dev/null || true; print $out
}
for desk in "two 24" "six 32"; do
  most=${desk#* }; desk=${desk% *}
  short=$(walk -stage ax -fixture $desk -hiddenItems "(contrast,mode,preset,colorMode,hdr,rotation,main)"); n=$(grep -cE "AX AX(Slider|MenuButton|Button|CheckBox)" $short || true)
  echo "The menu opens with $n controls for $desk displays"; [ $n -gt 5 ] && [ $n -le $most ] || { echo "The menu should open short"; exit 1; }
done
# Tools takes the place of the display's controls, so both are read.
seen=$(mktemp); cat $(walk -stage ax -fixture two -more 1 -hiddenItems "()") $(walk -stage ax -fixture two -tools 1 -hiddenItems "()") >$seen
missing=0
for w in "Move displays together" "Dell U3225QE brightness" "Dell U3225QE volume" "Controls for Xeneon Edge" "Text size" Contrast "Display mode" "Refresh rate" Input Connected Image "Color preset" "Color profile" "Color mode" Rotation Position Mirror "Picture in picture" "Black out" Settings "Keep Awake" "Match by Eye" "Same Text Size" "Virtual Screens" "Sleep Displays" "Cleaning Mode" "Bring All Back"; do
  grep -qF "[$w]" $seen || { echo "Missing from the panel: $w"; missing=1; }
done
[ $missing = 0 ] || exit 1
echo "All controls found"
keys=$(walk -stage keys -fixture two -hud "Top right, like macOS"); grep -E "KEYS|HUD" $keys; [ $(grep -c "KEYS .* ok" $keys) = 3 ] || { echo "The brightness keys do not work"; exit 1; }
grep -q "HUD ok" $keys || { echo "The brightness read-out is not at the top right, or its steps are wrong"; exit 1; }
clean=$(walk -stage clean -fixture two); grep CLEAN $clean; grep -q "CLEAN ok" $clean || { echo "Cleaning Mode lets keys through or does not end"; exit 1; }
drag=$(walk -stage drag -fixture two); grep DRAG $drag; [ $(grep -c "DRAG .* ok" $drag) = 2 ] || { echo "A slider does not follow the hand"; exit 1; }
