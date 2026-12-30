#!/usr/bin/env bash
# Start a standalone SDK control sampler as the foreground app in an isolated Mac
# runner. Only the temporary sampler has a bundle. No checkout files are read.
set -euo pipefail
[[ $# == 2 && -x "$1" && -d "$2" ]] || exit 2
probe="$(basename "$1")"
case "$probe" in
  small) manifest=buttons.json ;;
  checkbox) manifest=checkbox.json ;;
  *) echo "Unknown control probe" >&2; exit 2 ;;
esac
work="$(mktemp -d)"
for mode in standard compat; do
    out="$2"
    compat=""
    if [[ "$mode" == compat ]]; then
        out="$2/compat"
        compat='<key>UIDesignRequiresCompatibility</key><true/>'
        mkdir "$out"
    fi
    app="$work/$probe-$mode.app"
    bin="$app/Contents/MacOS"
    mkdir -p "$bin"
    cp "$1" "$bin/probe"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.dogsc.tests.$probe.$mode</string>
<key>CFBundleExecutable</key><string>probe</string>
<key>CFBundleName</key><string>$probe-$mode</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
$compat
</dict></plist>
PLIST
    /usr/bin/plutil -lint "$app/Contents/Info.plist" >/dev/null
    /usr/bin/codesign --force --sign - --timestamp=none "$app"
    /usr/bin/open -n -W "$app" --args "$out"
    test -s "$out/$manifest"
    printf '{"name":"%s","launcher":"open","mode":"%s","deployment":"14.0"}\n' \
        "$probe" "$mode" > "$out/probe.json"
done

