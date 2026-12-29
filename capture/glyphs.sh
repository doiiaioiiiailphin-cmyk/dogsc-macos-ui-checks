#!/usr/bin/env bash
# Offline. macOS 14+, Swift 6 toolchain, Python 3. No SwiftPM build or network use.
#   bash glyphs.sh DOGSC_CHECKOUT OUTPUT_DIR [--paths-only]
#   bash glyphs.sh --verify-source DOGSC_CHECKOUT
#   bash glyphs.sh --check OUTPUT_DIR [LOCAL_ICONS_JSON]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
python_bin=python3
if ! "$python_bin" -B -c 'import sys; assert sys.version_info >= (3, 8)' >/dev/null 2>&1; then
    python_bin=python
fi

glyph_audit() {
    "$python_bin" -B - "$@" <<'PY'
import hashlib
import json
import math
import platform
import re
import struct
import subprocess
import sys
from collections import Counter
from pathlib import Path

revision = "f57b46968b81fbf4bed287fe6e5ee68eb65639bc"
pins = {
    "line": ("DesignSystem/AppLineIcon.swift", "b6708b5e9b86069232f4765497ee47bab903a48c7f3e966f8ad86a59be81d75a"),
    "time": ("Editor/Timeline/EditorTimelineGlyph.swift", "c0b0f0079cc95ca517233df7207f9444e0aac6f281aa465a1e040b8c58de3073"),
    "rec": ("DesignSystem/RecorderGlyph.swift", "da38f0616c62cf854bb95d4be41d3964e9d9911bf6ef3f0cc1050449503697cc"),
    "dog": ("DesignSystem/DogArtwork.swift", "11c83f5b7b58a0cdcfbc778d50f7adbef64500feff332afdba52ba718b596b4b"),
    "mark": ("DesignSystem/DogMark.swift", "be7434361bba37fda3b204ceff766eb5216655f95c0cabf36841a19df94361d3"),
    "alias": ("DesignSystem/EditorSymbol.swift", "f1e85dcb6a83a9839473736b085ca81536df5a5a817a574ade7223e0d2ee0885"),
    "day": ("DesignSystem/EditorAppearanceToggleButton.swift", "c7d3f3635844d64a2f415a0f108f035cf7321c7dc825b63a2de18c0650ab0373"),
    "tokens": ("DesignSystem/EditorDesignTokens.swift", "51f3245c854396c692784d8576759f7417b82451866a29a2c1697503c26b2d73"),
}

def require(ok, detail):
    if not ok:
        raise SystemExit("glyph audit: " + str(detail))

def digest(data):
    return hashlib.sha256(data).hexdigest()

def jsonfile(path, obj):
    path.write_text(json.dumps(obj, indent=2, ensure_ascii=False, sort_keys=True) + "\n", encoding="utf-8")

def sources(root, harness, build=None):
    directory = root / "Sources/DogSCApp"
    files, hashes, portions = {}, {}, {}
    for key, (name, expected) in pins.items():
        data = (directory / name).read_bytes().replace(b"\r\n", b"\n")
        require(digest(data) == expected, "expected v0.4.3 " + name)
        files[key] = data.decode("utf-8")
        hashes[name] = expected

    def portion(key, piece, label=None):
        source = files[key]
        require(piece and source.count(piece) == 1, "ambiguous source span " + key)
        start = source.index(piece)
        portions[label or key] = {
            "source": pins[key][0], "firstLine": 1 + source[:start].count("\n"),
            "lastLine": 1 + source[:start + len(piece.rstrip("\n"))].count("\n"),
            "sha256": digest(piece.encode("utf-8"))
        }
        return piece

    # Exact source spans only. No replacements in any Path/Canvas implementation.
    # The remainder of these source files contains unrelated views, system symbol
    # fallbacks or typography. None of those views are used by this harness.
    alias = portion("alias", files["alias"].split("/// A drawn glyph for a symbol name.")[0])
    mark = portion("mark", files["mark"].split("extension DogMark {")[0])
    tokens = portion("tokens", files["tokens"].split("enum EditorStateWash {")[0])
    day = portion("day", files["day"][files["day"].index("struct SkyDaylight:"):])
    app = portion("line", files["line"])
    rec = portion("rec", files["rec"])
    for key in ["time", "dog"]:
        portion(key, files[key])

    def closure(key, s, opening, ending):
        start = s.index(opening) + len("Canvas ")
        end = s.index(ending, start)
        piece = s[start:end + 1]
        require(piece.startswith("{") and piece.endswith("}") and piece.count("{") == piece.count("}"),
                "broken Canvas closure " + key)
        return portion(key, piece, key + "-canvas")

    recorder = closure("rec", rec, "Canvas { ctx, _ in", "}.frame(width: size, height: mark")
    light = closure("day", day, "Canvas { g, size in", "}\n    }\n}\n")
    icon_enum = app.split("enum Kind: Equatable {", 1)[1].split("\n    }", 1)[0]
    icons = [x.strip() for line in re.findall(r"^\s*case ([^\n]+)$", icon_enum, re.M) for x in line.split(",")]
    marks = [x.strip() for x in re.search(r"enum Mark \{ case ([^}]+)\}", rec).group(1).split(",")]
    aliases = {name: target for clause, target in re.findall(r"^\s*case ([^:\n]+): \.(\w+)", alias, re.M)
               for name in re.findall(r'"([^"]+)"', clause)}
    require(len(icons) == len(set(icons)) == 142 and len(marks) == len(set(marks)) == 12,
            "unexpected app/recorder cases")
    require(len(aliases) == 202 and set(aliases.values()) <= set(icons), "catalog aliases")
    require(all(re.fullmatch(r"[a-zA-Z]\w*", x) for x in icons + marks), "case syntax")
    require('cornerRadii: RectangleCornerRadii(' in app, 'window face source')
    small, menu = re.findall(r"iris\(radius: ([\d.]+)\)", files["mark"])
    detail, simple = re.search(r"iris\(radius: \(detail \? ([\d.]+) : ([\d.]+)\)", files["dog"]).groups()
    irises = [("small", small), ("menuBar", menu), ("detail", detail), ("simple", simple)]
    enum = """import SwiftUI
enum CatalogInput {
    static let icons: [AppLineIcon.Kind] = [%s]
    static let marks: [RecorderGlyph.Mark] = [%s]
    static let aliases: [String] = %s
    static let irises: [(String, CGFloat)] = [%s]
}

extension RecorderGlyph {
    func observePaths() -> [AuditLayer] {
        AuditContext.observe(CGSize(width: size, height: mark == .arrows ? 2 * size : size),
                             roles: ["face", "solid", "line"], %s)
    }
}

extension SkyDaylight {
    func observePaths(size: CGSize) -> [AuditLayer] {
        AuditContext.observe(size, roles: ["face", "outline"] + (0..<8).map { "ray\\($0)" }, %s)
    }
}
""" % (", ".join("." + s for s in icons), ", ".join("." + s for s in marks),
       json.dumps(sorted(aliases)), ", ".join('("iris.%s", %s)' % x for x in irises), recorder, light)
    require(recorder in enum and light in enum, "lost Canvas code")
    harness_bytes = harness.read_bytes().replace(b"\r\n", b"\n")
    # Same-file private access without editing the original or disabling compiler checks.
    parts = {
        "AppLineIconWithAudit.swift": app + "\n" + harness_bytes.decode("utf-8"),
        "CatalogInput.swift": enum, "EditorSymbolCatalog.swift": alias,
        "DogMark.swift": mark, "SkyInk.swift": tokens, "SkyDaylight.swift": "import SwiftUI\n" + day,
    }
    for part in list(parts.values()) + [files[k] for k in ("rec", "time", "dog")]:
        require(all(x not in part for x in ("Image(systemName:", "systemSymbolName:", "NSFont", "CTFont", "CGFont", ".font(")),
                "unexpected system glyph or font reference")
    if build is not None:
        for name, code in parts.items():
            (build / name).write_bytes(code.encode("utf-8"))
    return {"revision": revision, "tag": "v0.4.3", "files": hashes, "spans": portions,
            "harnessSHA256": digest(harness_bytes), "expectedAliases": aliases,
            "icons": icons, "marks": marks}

def validate(out, meta, local=None):
    path_file = out / "paths.json"
    data = json.loads(path_file.read_text(encoding="utf-8"))
    require(meta["revision"] == revision and meta["files"] == {v[0]: v[1] for v in pins.values()},
            "source provenance")
    require(data["aliases"] == meta["expectedAliases"] and len(data["aliases"]) == 202, "alias dispatch")
    glyphs = {g["name"]: g for g in data["glyphs"]}
    families = Counter(g["family"] for g in data["glyphs"])
    require(families == {"AppLineIcon": 142, "TimelineGlyph": 40, "RecorderGlyph": 24,
                         "DogArtwork": 1, "SkyDaylight": 5} and len(glyphs) == 212, families)
    require(set(meta["icons"]) == {k for k, g in glyphs.items() if g["family"] == "AppLineIcon"}, "icon set")
    require(set(data["aliases"].values()) <= set(meta["icons"]), "unexpected alias targets")
    counts = {"M": 2, "L": 2, "Q": 4, "C": 6, "Z": 0}
    def finite(v):
        return isinstance(v, (int, float)) and math.isfinite(v)
    rows = ["id\tfamily\twidth\theight\tcommands\tlayers\tgeometry_sha256"]
    total = 0
    empty = []
    diagnostics = []
    for name, g in sorted(glyphs.items()):
        require(re.fullmatch(r"[a-zA-Z0-9.]+", name) and g["width"] > 0 and g["height"] > 0, "invalid name or size")
        n = 0
        for layer in g["layers"]:
            require(len(layer["transform"]) == 6 and all(map(finite, layer["transform"])), name + " transform")
            require(0 <= layer["opacity"] <= 1 and layer["operation"] in ("source", "fill", "stroke"), name + " operation")
            if layer["operation"] == "stroke":
                require(finite(layer["stroke"]["width"]) and layer["stroke"]["width"] > 0, name + " stroke width")
            key = name + "." + layer["role"]
            blank = layer.get("beforeTransformIsEmpty", layer["sourceIsEmpty"])
            require(isinstance(blank, bool) and blank == (not layer["commands"]), key + " empty status")
            if blank:
                empty.append(key)
            if "bridgeForEmptySource" in layer:
                require(blank and layer["bridgeForEmptySource"], key + " diagnostic on nonempty path")
                diagnostics.append(key)
                for raw in layer["bridgeForEmptySource"]:
                    require(raw and len(raw) - 1 == counts.get(raw[0]) and
                            all(finite(v) or v in ("+Infinity", "-Infinity", "NaN") for v in raw[1:]),
                            key + " invalid empty bridge diagnostic")
            for cmd in layer["commands"]:
                require(cmd and len(cmd) - 1 == counts.get(cmd[0]) and all(map(finite, cmd[1:])), key + " non-finite or invalid command " + repr(cmd))
                n += 1
        require(n, "empty " + name)
        total += n
        roles = ",".join(layer["role"] + "=" + str(len(layer["commands"])) for layer in g["layers"])
        code = digest(json.dumps(g["layers"], sort_keys=True, separators=(",", ":")).encode("ascii"))
        rows.append("\t".join(map(str, [name, g["family"], g["width"], g["height"], n, roles, code])))

    require("settings.accent" in empty, "settings accent is expected to be empty")
    face = next(x for x in glyphs["window"]["layers"] if x["role"] == "face")
    require(sum(cmd[0] in ("C", "Q") for cmd in face["commands"]) >= 2, "window corner curves")
    require(glyphs["recorder.arrows"]["height"] == 40, "recorder arrows canvas")
    affected = sorted(mark for mark in meta["marks"]
                      if glyphs["recorder." + mark]["layers"] != glyphs["recorder." + mark + ".muted"]["layers"])
    require(affected == ["camera", "mic", "speaker"], "mute branches: " + repr(affected))
    require(len(glyphs["dogArtwork"]["layers"]) == 11, "artwork paths")
    require(len(glyphs["daylight.0"]["layers"]) == 10 and len(glyphs["daylight.100"]["layers"]) == 2, "daylight stages")

    expected = {k: (g["width"], g["height"], k) for k, g in glyphs.items() if k != "dogArtwork"}
    expected.update({"dogMark.%d.%s" % (side, scheme): (side, side, "dogArtwork")
                     for side in [17, 24, 25, 26, 40, 41, 66, 320] for scheme in ["light", "dark"]})
    needed = {(name, scale) for name in expected for scale in (1, 2)} if meta["images"] else set()
    hashes = {"paths.json": digest(path_file.read_bytes())}
    for image in data["references"]:
        name, scale = image["name"], image["scale"]
        require((name, scale) in needed, "unexpected reference " + name)
        needed.remove((name, scale))
        file = "%dx/%s.png" % (scale, name)
        w, h, symbol = expected[name]
        require(image["file"] == file and image["symbol"] == symbol, file)
        raw = (out / file).read_bytes()
        require(raw[:8] == b"\x89PNG\r\n\x1a\n" and
                struct.unpack(">II", raw[16:24]) == (image["width"], image["height"]) == (w * scale, h * scale), file)
        hashes[file] = digest(raw)
    require(not needed, "incomplete image set")
    tsv = ("\n".join(rows) + "\n").encode("utf-8")
    hashes["checks.tsv"] = digest(tsv)
    if local is not None:
        doc = json.loads(local.read_text(encoding="utf-8"))
        require(doc["source"]["commit"] == revision, "local revision")
        require({x["name"] for x in doc["glyphs"]} ==
                {n for n, g in glyphs.items() if g["family"] in {"AppLineIcon", "TimelineGlyph"}},
                "local AppLineIcon or TimelineGlyph set")
        require({x["name"] for x in doc["recorderGlyph"]} == set(meta["marks"]), "local RecorderGlyph set")
        require({x["alias"]: x["target"] for x in doc["aliases"]["editorAliasEntries"]} == data["aliases"],
                "local EditorSymbol aliases")
        print("Local catalog IDs and alias targets verified. No raster comparison performed.")
    print("Checked", len(glyphs), "entries,", total, "commands,", len(data["references"]), "native PNGs.")
    print(len(empty), "empty source layers,", len(diagnostics), "nonempty bridge diagnostics.")
    return tsv, hashes, {"emptySourceLayers": empty, "bridgeDiagnostics": diagnostics, "families": dict(families), "commands": total, "mutedChanges": affected,
                         "images": len(data["references"]), "aliases": len(data["aliases"])}

mode = sys.argv[1]
if mode in ("source", "build"):
    checkout = Path(sys.argv[2]).resolve(strict=True)
    harness = Path(sys.argv[3]).resolve(strict=True)
    work = Path(sys.argv[4]) if mode == "build" else None
    meta = sources(checkout, harness, work)
    if work is not None:
        meta.update({
            "images": sys.argv[5] == "--images",
            "platform": platform.platform(),
            "swift": subprocess.check_output(["xcrun", "swiftc", "--version"], text=True).strip(),
            "scriptSHA256": digest(Path(sys.argv[6]).read_bytes().replace(b"\r\n", b"\n")),
            "coordinates": "Top left, y down. Native layer coordinates. Apply [a,b,c,d,tx,ty] to each layer.",
            "commandsFormat": "M x y | L x y | Q cx cy x y | C c1x c1y c2x c2y x y | Z. CGPath.applyWithBlock.",
            "method": {
                "emptyLayers": "beforeTransformIsEmpty or sourceIsEmpty confirms empty geometry. bridgeForEmptySource contains the raw CGPath stream including IEEE sentinels, never drawable data.",
                "AppLineIcon": "Same-file extension: original Drawing.path(in:), lineWidth, isSolid, faceOpacity.",
                "TimelineGlyph": "Original TimelineGlyph.paths at 24 pt.",
                "RecorderGlyph": "Verbatim SwiftUI Canvas closure with a path observer. Both muted values at 20 pt.",
                "SkyDaylight": "Verbatim SwiftUI Canvas closure with a path observer. Five samples of phase, no timing claims.",
                "DogArtwork": "Source CGPaths, not flattened paint. DogMark references retain original fills and clipping.",
                "aliases": "Application catalog string dispatch only. No system symbol or font extraction.",
                "images": "SwiftUI ImageRenderer of original views. Black foreground in light scheme, DogMark in both schemes."
            }
        })
        jsonfile(work / "meta.json", meta)
    print("Verified 8 original DogSC v0.4.3 files, two verbatim Canvas closures, 142 app marks, 12 recorder marks and 202 alias names.")
elif mode == "guard":
    checkout, out = (Path(x).resolve() for x in sys.argv[2:4])
    require(out != checkout and checkout not in out.parents, "output must be outside DogSC")
    require(not out.exists() or (out.is_dir() and not any(out.iterdir())), "output must be empty")
elif mode in ("report", "check"):
    out = Path(sys.argv[2])
    manifest = out / "manifest.json"
    meta = json.loads((Path(sys.argv[3]) if mode == "report" else manifest).read_text(encoding="utf-8"))
    tsv, hashes, counts = validate(out, meta, Path(sys.argv[3]) if mode == "check" and len(sys.argv) == 4 else None)
    if mode == "report":
        (out / "checks.tsv").write_bytes(tsv)
        meta.update({"sha256": hashes, "counts": counts})
        jsonfile(manifest, meta)
    else:
        require(meta["sha256"] == hashes and meta["counts"] == counts and (out / "checks.tsv").read_bytes() == tsv,
                "manifest or table differs from outputs")
else:
    raise SystemExit(2)
PY
}

if [[ $# -eq 2 && "$1" == --verify-source ]]; then
    glyph_audit source "$2" "$here/Glyphs.swift"
    exit
fi
if [[ $# -ge 2 && $# -le 3 && "$1" == --check ]]; then
    shift
    glyph_audit check "$@"
    exit
fi
if [[ $# -lt 2 || $# -gt 3 ]]; then
    echo "Usage: bash glyphs.sh DOGSC_CHECKOUT OUTPUT_DIR [--paths-only]" >&2
    exit 2
fi
mode=--images
if [[ $# -eq 3 ]]; then
    [[ "$3" == --paths-only ]] || { echo "Unknown mode" >&2; exit 2; }
    mode="$3"
fi
[[ "$(uname -s)" == Darwin ]] || { echo "Native extraction requires macOS." >&2; exit 2; }
src="$(cd "$1" && pwd -P)"
glyph_audit guard "$src" "$2"
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
work="$(mktemp -d "$out/.glyphs.XXXXXXXX")"
cleanup() {
    case "$work" in "$out"/.glyphs.????????) rm -rf -- "$work" ;; esac
}
trap cleanup EXIT
mkdir "$work/result"
glyph_audit build "$src" "$here/Glyphs.swift" "$work" "$mode" "$0"
root="$src/Sources/DogSCApp"
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    -parse-as-library -module-name DogSCGlyphAudit "$work"/*.swift \
    "$root/DesignSystem/RecorderGlyph.swift" "$root/DesignSystem/DogArtwork.swift" \
    "$root/Editor/Timeline/EditorTimelineGlyph.swift" -o "$work/probe"
"$work/probe" "$work/result" "$mode"
glyph_audit report "$work/result" "$work/meta.json"
glyph_audit source "$src" "$here/Glyphs.swift"
for entry in "$work"/result/*; do mv -n "$entry" "$out/"; done
glyph_audit check "$out"
