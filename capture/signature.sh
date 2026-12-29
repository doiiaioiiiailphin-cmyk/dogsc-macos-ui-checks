#!/usr/bin/env bash
# Render only DogSC's two complete, fixed brand lockups. No input text.
set -euo pipefail
[[ $# == 2 && "$(uname -s)" == Darwin ]] || { echo "Usage: bash signature.sh DOGSC_CHECKOUT OUTPUT_DIR" >&2; exit 2; }
root="$(cd "$1" && pwd -P)"
src="$root/Sources/DogSCApp/DesignSystem/DogMark.swift"
test "$(shasum -a 256 "$src" | cut -d' ' -f1)" = be7434361bba37fda3b204ceff766eb5216655f95c0cabf36841a19df94361d3
python3 -B - "$root" "$2" <<'PY'
import sys
from pathlib import Path
root, out = (Path(arg).resolve() for arg in sys.argv[1:])
if out == root or root in out.parents or (out.exists() and any(out.iterdir())):
    raise SystemExit("Please supply an empty output outside the checkout")
PY
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
work="$(mktemp -d "$out/.signature.XXXXXXXX")"
cleanup() {
    case "$work" in "$out"/.signature.????????) rm -rf -- "$work" ;; esac
}
trap cleanup EXIT
{
    printf '%s\n' 'import AppKit' 'import SwiftUI'
    sed -n '49,55p' "$src"
    cat <<'SWIFT'
@main @MainActor
struct SignatureAudit {
    static func main() throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for side in [25, 48] {
            for factor in [1, 2] {
                let original = DogSignature(size: CGFloat(side))
                let renderer = ImageRenderer(content: original.foregroundStyle(.black))
                renderer.scale = CGFloat(factor)
                guard let cg = renderer.cgImage,
                      let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                let name = "DogSignature-\(side)-\(factor)x.png"
                try png.write(to: output.appendingPathComponent(name), options: .withoutOverwriting)
                print(name, cg.width, cg.height)
            }
        }
    }
}
SWIFT
} > "$work/Signature.swift"
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    -parse-as-library "$work/Signature.swift" -o "$work/probe"
"$work/probe" "$out"
python3 -B - "$out" "$src" <<'PY'
import hashlib, json, sys
from pathlib import Path
out, source = map(Path, sys.argv[1:])
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
data = {"revision":"f57b46968b81fbf4bed287fe6e5ee68eb65639bc", "files":{"DesignSystem/DogMark.swift":sha(source)},
        "spans":{"DogSignature":{"source":"DesignSystem/DogMark.swift","firstLine":49,"lastLine":55}},
        "sha256":{p.name:sha(p) for p in out.glob("DogSignature-*.png")}}
(out / "manifest.json").write_text(json.dumps(data,indent=2,sort_keys=True)+"\n",encoding="utf8")
PY

