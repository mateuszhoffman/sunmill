#!/usr/bin/env bash
# Builds the public download into build/release. Signed without a certificate: an Apple Development
# signature contains the developer's email address. Stripped: debug info contains their home folder.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(sed -nE 's/.*MARKETING_VERSION: "(.*)"/\1/p' project.yml)"
out="build/release"
stage="$(mktemp -d)"
mkdir -p "$out"

# What is published is what was committed and tested.
[[ -z "$(git status --porcelain)" ]] || { echo "Uncommitted changes: stopping." >&2; exit 1; }
check=./check.sh; ! command -v full-check >/dev/null || check=full-check # it remembers that this exact code already passed
mkdir -p build; $check >build/release-check.log 2>&1 || { tail -20 build/release-check.log; exit 1; }

xcodegen generate >/dev/null
xcodebuild -project Sunmill.xcodeproj -scheme Sunmill -configuration Release -derivedDataPath .build/public \
  -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES clean build >build/release.log 2>&1 \
  || { grep 'error:' build/release.log; exit 1; }

app=".build/public/Build/Products/Release/Sunmill.app"
codesign --verify --deep --strict "$app"
# Read first, then compare. In "codesign | grep -q", grep can leave early, and pipefail then turns a match into a miss.
signed="$(codesign -dvv "$app" 2>&1)"
rights="$(codesign -d --entitlements - "$app" 2>/dev/null)"
[[ "$signed" != *Authority=* ]] || { echo "Signed with a personal certificate: stopping." >&2; exit 1; }
[[ "$signed" == *runtime* ]] || { echo "No hardened runtime: stopping." >&2; exit 1; }
[[ "$rights" != *get-task-allow* && "$rights" != *allow-dyld* ]] || { echo "The app would accept injected code: stopping." >&2; exit 1; }
for tool in sunmill sunmill-guard; do
  rights="$(codesign -d --entitlements - "$app/Contents/Helpers/$tool" 2>/dev/null)"
  [[ "$rights" != *get-task-allow* ]] || { echo "$tool would accept injected code: stopping." >&2; exit 1; }
done
if grep -raqE "$HOME|Apple Development:" "$app"; then echo "Personal data in the app: stopping." >&2; exit 1; fi

[[ "$("$app/Contents/MacOS/Sunmill" --version 2>&1)" == "$version" ]] || { echo "The finished app does not start: stopping." >&2; exit 1; }

cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Sunmill -srcfolder "$stage" -format UDZO "$out/Sunmill-$version.dmg"
ditto -c -k --norsrc --keepParent "$app" "$out/Sunmill-$version.zip"
cd "$out"
shasum -a 256 "Sunmill-$version.dmg" "Sunmill-$version.zip" | tee SHA256SUMS.txt

# The feed the app reads. The signature comes from the private key "sunmill" in the keychain of whoever releases.
signature="$("$OLDPWD/.build/public/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update" --account sunmill "Sunmill-$version.zip")"
notes="$(awk -v v="## $version " 'index($0, v) == 1 {on = 1; next} /^## / {on = 0} on && /^- / {sub(/^- /, ""); gsub(/&/, "\\&amp;"); gsub(/</, "\\&lt;"); print "<li>" $0 "</li>"}' "$OLDPWD/CHANGELOG.md")"
[[ "$signature" == *edSignature=* && -n "$notes" ]] || { echo "No signature, or no changelog entry for $version: stopping." >&2; exit 1; }
cat >appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Sunmill</title>
    <item>
      <title>$version</title>
      <pubDate>$(LC_ALL=C date -u -R)</pubDate>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description><![CDATA[<ul>$notes</ul>]]></description>
      <enclosure url="https://github.com/mateuszhoffman/sunmill/releases/download/v$version/Sunmill-$version.zip" type="application/octet-stream" $signature />
    </item>
  </channel>
</rss>
XML
xmllint --noout appcast.xml
echo "Upload all four files to the release v$version: the .dmg, the .zip, SHA256SUMS.txt and appcast.xml."
