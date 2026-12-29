#!/usr/bin/env bash
# Render the three complete DogSC provider controls directly from v0.4.3.
set -euo pipefail
[[ $# == 2 && "$(uname -s)" == Darwin ]] || { echo "Usage: bash providers.sh DOGSC_CHECKOUT OUTPUT_DIR" >&2; exit 2; }
root="$(cd "$1" && pwd -P)"
here="$(cd "$(dirname "$0")" && pwd -P)"
ui="$root/Sources/DogSCApp/Agent/EditorAIInspector.swift"
model="$root/Sources/DogSCApp/Agent/AgentChat.swift"
ink="$root/Sources/DogSCApp/DesignSystem/EditorDesignTokens.swift"
test "$(shasum -a 256 "$ui" | cut -d' ' -f1)" = aa11a0f628cc5ba5cb22176c018e1e3b75221b7b6c2b25edea55c3ef025562fe
test "$(shasum -a 256 "$model" | cut -d' ' -f1)" = cf66a7243434bcbc166e889905318d80be1e7c3844cf796fcce4eb9e3eaa698f
test "$(shasum -a 256 "$ink" | cut -d' ' -f1)" = 51f3245c854396c692784d8576759f7417b82451866a29a2c1697503c26b2d73
python3 -B - "$root" "$2" <<'PY'
import sys
from pathlib import Path
root, out = (Path(arg).resolve() for arg in sys.argv[1:])
if out == root or root in out.parents or (out.exists() and any(out.iterdir())):
    raise SystemExit("Please supply an empty output outside the checkout")
PY
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
work="$(mktemp -d "$out/.providers.XXXXXXXX")"
cleanup() {
    case "$work" in "$out"/.providers.????????) rm -rf -- "$work" ;; esac
}
trap cleanup EXIT
{
    sed -n '1,93p' "$ink"
    sed -n '/^struct Command: Encodable {/,/^}/p' "$here/Glyphs.swift"
    printf '%s\n' 'enum AgentChatModel {'
    sed -n '16,18p' "$model"
    printf '%s\n' '}' '}'
    sed -n '27,131p' "$ui"
    cat <<'SWIFT'
@main @MainActor
struct ProviderAudit {
    static func main() throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let size: CGFloat = 28
SWIFT
    sed -n '32p' "$ui"
    cat <<'SWIFT'
        let rect = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
        var geometry: [String: [Command]] = [:]
        for provider in AgentChatModel.Provider.allCases {
            let shape: Path
            switch provider {
            case .codex: shape = CodexKnotShape().path(in: rect)
            case .claude: shape = ClaudeStarburstShape().path(in: rect)
            case .gemini: shape = AntigravityMarkShape().path(in: rect)
            }
            geometry[provider.rawValue] = Command.read(shape.cgPath)
            let original = AgentProviderLogo(provider: provider, size: size)
            for (scheme, label) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                for factor in [1, 2] {
                    let renderer = ImageRenderer(content: original.environment(\.colorScheme, scheme))
                    renderer.scale = CGFloat(factor)
                    guard let cg = renderer.cgImage, cg.width == factor*28, cg.height == factor*28,
                          let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
                    else { throw CocoaError(.fileWriteUnknown) }
                    let name = "provider.\(provider.rawValue).\(label).\(factor)x.png"
                    try png.write(to: output.appendingPathComponent(name), options: .withoutOverwriting)
                    print(name, cg.width, cg.height)
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(geometry).write(to: output.appendingPathComponent("providers.json"))
    }
}
SWIFT
} > "$work/Providers.swift"
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    -parse-as-library "$work/Providers.swift" -o "$work/probe"
"$work/probe" "$out"
python3 -B - "$out" "$ui" "$model" "$ink" <<'PY'
import hashlib, json, sys
from pathlib import Path
out, ui, model, ink = map(Path, sys.argv[1:])
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
data = {"revision":"f57b46968b81fbf4bed287fe6e5ee68eb65639bc",
        "files":{f.parent.name + "/" + f.name:sha(f) for f in (ui, model, ink)},
        "spans":{"AgentProviderLogo":{"source":"Agent/EditorAIInspector.swift","firstLine":27,"lastLine":131},
                 "providerCases":{"source":"Agent/AgentChat.swift","firstLine":16,"lastLine":18},
                 "palette":{"source":"DesignSystem/EditorDesignTokens.swift","firstLine":1,"lastLine":93}},
        "sha256":{p.name:sha(p) for p in out.glob("provider.*.png")}}
if len(data["sha256"]) != 12:
    raise SystemExit("Incomplete provider sample set")
data["sha256"]["providers.json"] = sha(out / "providers.json")
(out / "manifest.json").write_text(json.dumps(data,indent=2,sort_keys=True)+"\n",encoding="utf8")
PY

