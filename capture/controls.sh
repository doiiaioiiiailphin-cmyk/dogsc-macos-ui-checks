#!/usr/bin/env bash
# bash capture/controls.sh DOGSC_CHECKOUT EMPTY_OUTPUT_DIR
# bash capture/controls.sh --take-disabled DOGSC_CHECKOUT EMPTY_OUTPUT_DIR
# bash capture/controls.sh --verify-source DOGSC_CHECKOUT
# Keep Glyphs.swift from the companion audit in the same directory.
set -euo pipefail
mode=--all
if [[ "${1:-}" == --take-disabled ]]; then
    mode=--take-disabled
    shift
fi
[[ $# == 2 ]] || { echo "Usage: bash controls.sh DOGSC_CHECKOUT EMPTY_OUTPUT_DIR" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd -P)"
python_bin=python3
if ! "$python_bin" -B -c 'import sys; assert sys.version_info >= (3, 8)' >/dev/null 2>&1; then
    python_bin=python
fi
control_audit() {
    "$python_bin" -B - "$@" <<'PY'
import base64, hashlib, json, re, struct, sys
from pathlib import Path
def digest(b):
    return hashlib.sha256(b).hexdigest()
def check(ok, name):
    if not ok:
        raise SystemExit("controls audit: " + str(name))
pins = {
    "line": ("DesignSystem/AppLineIcon.swift", "b6708b5e9b86069232f4765497ee47bab903a48c7f3e966f8ad86a59be81d75a"),
    "time": ("Editor/Timeline/EditorTimelineGlyph.swift", "c0b0f0079cc95ca517233df7207f9444e0aac6f281aa465a1e040b8c58de3073"),
    "rec": ("DesignSystem/RecorderGlyph.swift", "da38f0616c62cf854bb95d4be41d3964e9d9911bf6ef3f0cc1050449503697cc"),
    "dog": ("DesignSystem/DogArtwork.swift", "11c83f5b7b58a0cdcfbc778d50f7adbef64500feff332afdba52ba718b596b4b"),
    "mark": ("DesignSystem/DogMark.swift", "be7434361bba37fda3b204ceff766eb5216655f95c0cabf36841a19df94361d3"),
    "day": ("DesignSystem/EditorAppearanceToggleButton.swift", "c7d3f3635844d64a2f415a0f108f035cf7321c7dc825b63a2de18c0650ab0373"),
    "tokens": ("DesignSystem/EditorDesignTokens.swift", "51f3245c854396c692784d8576759f7417b82451866a29a2c1697503c26b2d73"),
    "shelf": ("Editor/Library/EditorShelfSymbol.swift", "827d2330325cd52a4490dac5e0a8c393ed8530b8d305df688b989995e1f5cc96"),
    "rail": ("Editor/Library/EditorLibraryRail.swift", "b2a8315ed0f2ca4d411f5072e97f1f8aa6b47060de8b0e98b347abab6443e7ff"),
    "chrome": ("Editor/Shell/EditorWindowChromeInteraction.swift", "d0f4eb37a09b4cf7c4527edd7efaf84c1e2db41a6fb82fb4e04a98f024fd90fc"),
    "take": ("Capture/RecorderViews.swift", "165b5cee58510b71f4226ce14cda20d04b697dbd4a5705b6e3eb7f206358045d"),
    "studio": ("Capture/CameraStudio.swift", "7351707b2385aaecd8b3a951a0811780b1b3e17124aafad34f54f7fdcbe0c3ea"),
    "radio": ("Capture/RecorderPopover.swift", "82ba215872d8ab1d4c917260370b8ae62399cf893e3d80c29237d8e2f9a579d1"),
    "panel": ("Editor/Library/EditorLibraryPanel.swift", "6aa0d528c9560e77580e9a5cacbfe5ef4c8d8eb64b5aa1cfd909ab4d5534a564"),
    "motion": ("DesignSystem/RecorderSurfaceStyle.swift", "d25023def35b4c948790c486ea4517fdba4b5b307d0f4cf7573dbb0f9c51bf5d"),
    "intro": ("Onboarding/FirstLaunchIntroduction.swift", "d5fb6b5bb3cb04a08909f341465a548d7587dede19dc6c665f27c3c8cdf3e9eb"),
}
def harness(root, here):
    sources, spans = {}, {}
    for key, (name, expect) in pins.items():
        b = (root / "Sources/DogSCApp" / name).read_bytes().replace(b"\r\n", b"\n")
        check(digest(b) == expect, name)
        sources[key] = b.decode("utf8")
    def span(key, label, start="", stop="", include=""):
        raw = sources[key]
        a = raw.index(start)
        b = raw.index(stop, a) + len(include) if stop else len(raw)
        s = raw[a:b]
        check(s and s.endswith(include), label)
        spans[label] = dict(source=pins[key][0], firstLine=1+raw[:a].count("\n"),
                            lastLine=1+raw[:b].rstrip("\n").count("\n"), sha256=digest(s.encode("utf8")))
        return s
    def source(name):
        return (here / name).read_text("utf8")
    base, test = source("Glyphs.swift"), source("Controls.swift")
    writer = base[base.index("    mutating func snapshots<"):base.index("    mutating func add<")]
    common = base[:base.index("extension AppLineIcon {")] + base[base.index("struct Glyph: Encodable"):base.index("@main @MainActor")]
    icons = sources["line"].split("enum Kind: Equatable {",1)[1].split("\n    }",1)[0]
    tags = [x.strip() for line in re.findall(r"^\s*case ([^\n]+)$", icons, re.M) for x in line.split(",")]
    marks = [x.strip() for x in re.search(r"enum Mark \{ case ([^}]+)\}", sources["rec"]).group(1).split(",")]
    check((len(tags),len(marks)) == (142,12), "catalog cases")
    decl = "enum CatalogInput {\n static let icons: [AppLineIcon.Kind] = [" + ", ".join("."+x for x in tags) + "]\n"
    decl += " static let marks: [RecorderGlyph.Mark] = [" + ", ".join("."+x for x in marks) + "]\n}"
    decl += "\nenum EditorLibraryPanel {\n" + span("panel","page-cases","    enum Page:","        // Keep the persisted") + "\n}\n}"
    day = span("day", "daylight", "struct SkyDaylight:")
    closure = span("day","daylight-canvas","{ g, size in","}\n    }\n}\n","}")
    sky = r'''extension SkyDaylight {
        func observePaths(size: CGSize) -> [AuditLayer] {
            AuditContext.observe(size, roles: ["face", "outline"] + (0..<8).map { "ray\($0)" }, ''' + closure + ''')
        }
    }'''
    tones = span("tokens","palette",stop="enum EditorStateWash {")
    springs = span("tokens","spring","public enum SpringMotion {","// MARK: - Shared finishes")
    motion = span("motion","recorder-motion","enum RecorderMotion {","\n}\n","\n}")
    mark = span("mark","dog-mark",stop="extension DogMark {")
    portrait = span("mark","dog-portrait","enum DogLanding {")
    art = "struct IntroAsset {\n let scale: CGFloat\n let theme: DogLight\n" + span("intro","intro","    func makePortrait(side:", "\n}\nprivate extension CGRect") + "\n}"
    title = span("chrome","window-mark","    private enum WindowMark:", "    private func dot(")
    plate = span("take","plate","struct RecorderTakePlate:","struct RecorderTakeKey:")
    pen = span("chrome","window-stroke","StrokeStyle(lineWidth: 1.075", "))\n", ")")
    nib = span("rail","rail-stroke","StrokeStyle(lineWidth: active ? 1.8", "))\n", ")")
    radio = span("radio","radio","                    ZStack {\n                        Circle().strokeBorder(selected", "\n                }\n")
    shadow = span("mark","shadow","            DogMark(size: DogLanding.side)", "                .rotation3DEffect")
    key = span("take","take","        let side: CGFloat = stopping ? 36 : 38", "        .onHover { hovered = $0 }")
    take_view = span("take","take-view","struct RecorderTakeKey: View {","struct RecorderTakeIndicator: View")
    press = span("motion","take-press","struct RecorderPlainPressButtonStyle:","/// Each action keeps")
    take_label = span("studio","studio-label","                        RecorderTakeKey(stopping: recording)",
                      "                    .appButtonKeyboardFocus")
    disabled = span("studio","studio-disabled","                    .disabled(!recording && !ready)",
                    "                    .accessibilityLabel(")
    # Disabled, unfocused camera control. Replace only the actual recording
    # action with an empty closure and omit accessibility-only modifiers.
    camera = (take_view + "\n" + press + "\nextension ControlAudit {\n" +
              "    @ViewBuilder static func cameraTake(recording: Bool, ready: Bool) -> some View {\n" +
              "        Button(action: {}) {\n" + take_label + disabled + "    }\n}\n")
    extra = """
extension ControlAudit {
    static func windowStroke() -> StrokeStyle { %s }
    static func railStroke(active: Bool) -> StrokeStyle { %s }
    @ViewBuilder static func radio(selected: Bool) -> some View {
%s
    }
    @ViewBuilder static func portrait(colorScheme: ColorScheme, hot: Bool, tilt: CGPoint) -> some View {
%s
    }
    @ViewBuilder static func take(stopping: Bool, preview: Bool, hovered: Bool) -> some View {
%s
    }
%s
}
""" % (pen,nib,radio,shadow,key,writer)
    unit = "\n\n".join([common, decl, day, sky, tones, springs, motion, mark, portrait, art, title, plate, test, extra, camera])
    check(unit.count("{")==unit.count("}"),"generated braces")
    check(all(k not in unit for k in ("CTFont", "CGFont", "NSFont", "systemSymbolName", "Image(systemName:", ".font(")), "font-free")
    check(closure in unit and pen in unit and nib in unit and radio in unit and shadow in unit and key in unit, "span preservation")
    meta = {"revision":"f57b46968b81fbf4bed287fe6e5ee68eb65639bc","files":{p:h for p,h in pins.values()},
            "spans":spans, "harness":{n:digest(source(n).encode("utf8")) for n in ("Controls.swift","Glyphs.swift","controls.sh")},
            "generatedSHA256":digest(unit.encode("utf8")),
            "method":"Original SwiftUI controls, original shape methods, ImageRenderer at 1x and 2x. No system symbol or font data.",
            "phase":"0..100 geometry samples. Shelf stroke metadata only at original endpoints."}
    return unit, meta

def report(output):
    paths = json.loads((output/"controls.json").read_bytes())
    disabled = sys.argv[3] == "--take-disabled"
    templates = {} if disabled else json.loads((output/"native.json").read_bytes())
    meta = json.loads((output/"manifest.json").read_bytes())
    check(len(paths["glyphs"]) == (0 if disabled else 510), "control paths")
    check(len(templates) == (0 if disabled else 6704), "native template count " + str(len(templates)))
    check(len(paths["references"]) == (4 if disabled else 86), "native reference count " + str(len(paths["references"])))
    if disabled:
        check({r["file"] for r in paths["references"]} ==
              {f"{scale}x/take.disabled.{scheme}.png" for scale in (1,2) for scheme in ("light","dark")},
              "disabled take button set")
        meta["phase"]="CameraStudio ready=false, recording=false. No capture device or input."
    hashes = {f:digest((output/f).read_bytes()) for f in (["controls.json"] if disabled else ["native.json","controls.json"])}
    for name, text in templates.items():
        symbol, side, factor = name.split("/")
        n = int(side) * int(factor)
        raw = base64.b64decode(text, validate=True)
        check(raw[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II",raw[16:24]) ==
              (n, n*2 if symbol.startswith("recorder.arrows") else n),name)
    for ref in paths["references"]:
        raw = (output/ref["file"]).read_bytes()
        check(raw[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II",raw[16:24]) == (ref["width"],ref["height"]),ref["file"])
        hashes[ref["file"]] = digest(raw)
    meta.update({"sha256":hashes, "templates":len(templates),"paths":len(paths["glyphs"]),"images":len(paths["references"])})
    (output/"manifest.json").write_text(json.dumps(meta,indent=2,sort_keys=True)+"\n",encoding="utf8")
    print("Validated", len(templates), "native templates,", len(paths["glyphs"]), "controls,", len(paths["references"]), "images.")

mode = sys.argv[1]
if mode == "guard":
    root, out = (Path(p).resolve() for p in sys.argv[2:4])
    check(out != root and root not in out.parents, "output inside source")
    check(not out.exists() or (out.is_dir() and not any(out.iterdir())), "output must be empty")
elif mode in ("build","verify"):
    unit, meta = harness(Path(sys.argv[2]),Path(sys.argv[3]))
    print("Verified",len(pins),"v0.4.3 source hashes and",len(meta["spans"]),"verbatim source spans.")
    if mode == "build":
        work = Path(sys.argv[4])
        (work / "ControlAudit.swift").write_bytes(unit.encode("utf8"))
        (work / "result/manifest.json").write_text(json.dumps(meta), encoding="utf8")
else:
    check(mode=="report",mode)
    report(Path(sys.argv[2]))
PY
}
if [[ "$1" == --verify-source ]]; then
    control_audit verify "$2" "$here"
    exit
fi
[[ "$(uname -s)" == Darwin ]] || { echo "Native extraction requires macOS." >&2; exit 2; }
src="$(cd "$1" && pwd -P)"
control_audit guard "$src" "$2"
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
work="$(mktemp -d "$out/.controls.XXXXXXXX")"
cleanup() {
    case "$work" in "$out"/.controls.????????) rm -rf -- "$work" ;; esac
}
trap cleanup EXIT
mkdir "$work/result"
control_audit build "$src" "$here" "$work"
root="$src/Sources/DogSCApp"
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -swift-version 5 -parse-as-library \
    -module-name DogSCControlAudit "$work/ControlAudit.swift" \
    "$root/DesignSystem/AppLineIcon.swift" "$root/DesignSystem/RecorderGlyph.swift" \
    "$root/DesignSystem/DogArtwork.swift" "$root/Editor/Timeline/EditorTimelineGlyph.swift" \
    "$root/Editor/Library/EditorShelfSymbol.swift" -o "$work/probe"
"$work/probe" "$work/result" "$mode"
control_audit report "$work/result" "$mode"
control_audit verify "$src" "$here"
for entry in "$work"/result/*; do mv -n "$entry" "$out/"; done

