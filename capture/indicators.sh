#!/usr/bin/env bash
# Usage: bash capture/indicators.sh DOGSC_CHECKOUT EMPTY_OUTPUT_DIR
# Offscreen, isolated control harness. Images come from only our own views.
set -euo pipefail
[[ $# == 2 && "$(uname -s)" == Darwin ]] || { echo "Usage: bash indicators.sh DOGSC_CHECKOUT OUTPUT_DIR" >&2; exit 2; }
root="$(cd "$1" && pwd -P)"
here="$(cd "$(dirname "$0")" && pwd -P)"
python3 -B - "$root" "$2" <<'PY'
import sys
from pathlib import Path
root, out = (Path(arg).resolve() for arg in sys.argv[1:])
if out == root or root in out.parents or (out.exists() and any(out.iterdir())):
    raise SystemExit("Please supply an empty output outside the checkout")
PY
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
work="$(mktemp -d "$out/.indicators.XXXXXXXX")"
cleanup() {
    case "$work" in "$out"/.indicators.????????) rm -rf -- "$work" ;; esac
}
trap cleanup EXIT
python3 -B - "$root" "$out" "$here" "$work" <<'PY'
import sys, hashlib, json
from pathlib import Path
root, out, here, work = (Path(arg).resolve() for arg in sys.argv[1:])
pins = {
    "palette":("DesignSystem/EditorDesignTokens.swift","51f3245c854396c692784d8576759f7417b82451866a29a2c1697503c26b2d73"),
    "motion":("DesignSystem/RecorderSurfaceStyle.swift","d25023def35b4c948790c486ea4517fdba4b5b307d0f4cf7573dbb0f9c51bf5d"),
    "take":("Capture/RecorderViews.swift","165b5cee58510b71f4226ce14cda20d04b697dbd4a5705b6e3eb7f206358045d"),
    "count":("Capture/RecorderCountdown.swift","7a07908ad795a62575c9f4a2f475b648f9c820cee69560ae0cadd6fa1d1ddb17"),
    "ring":("DesignSystem/ActivityRing.swift","419f3b34d2a06d763ea8c0135f7e4fc92e33a09aeac535905a725cb94815025a"),
    "head":("Editor/Playback/EditorPlaybackSurface.swift","9182e8ec582533e83bf44957ec734107817bddc785277fee12d70229bde95363"),
}
def digest(b): return hashlib.sha256(b).hexdigest()
spans, files = {}, {}
for key,(f,sha) in pins.items():
    raw = (root/"Sources/DogSCApp"/f).read_bytes().replace(b"\r\n",b"\n")
    if digest(raw) != sha: raise SystemExit("Changed input: "+f)
    files[key] = raw.decode("utf8").splitlines()
def span(name,k,a,b):
    data = "\n".join(files[k][a-1:b])+"\n"
    spans[name] = dict(source=pins[k][0],firstLine=a,lastLine=b,sha256=digest(data.encode()))
    return data
base = (here / "Glyphs.swift").read_text("utf8")
i = base.index("struct Command: Encodable")
command = base[i:base.index("\n}",i)+2]+"\n"
unit = (span("palette","palette",1,93)+span("spring","palette",149,184)+span("motion","motion",18,27)
    + command + "func appLocalized(_ key: String) -> String { key }\n"
    + span("ActivityRing","ring",1,101)+span("RecorderTakePlate","take",476,484)
    + span("RecorderTakeIndicator","take",513,556)+span("RecorderCountdownDial","count",106,133)
    + span("TimelinePlayheadGeometry","head",176,185)+span("EditorPlayheadColor","head",581,583))
# The two static fixtures bind existing state for settled and reduced-motion
# views. The NSView-backed ActivityRing is separate from the SwiftUI backing.
unit += r'''
struct ReducedPlate: View {
    let initial: Int
    let seconds: Int
    let reduced = true
    let drained = false
''' + span("reducedDial","count",112,125) + r'''
    }
}
struct StandingDial: View {
    let seconds: Int
    let initial: Int
    func RecorderCountdownDial(seconds: Int) -> ReducedPlate {
        ReducedPlate(initial: initial, seconds: seconds)
    }
    var body: some View {
''' + span("leadInPlate","count",91,93) + r'''
    }
}
struct IndicatorBacking: View {
    let state: RecorderTakeIndicator.Phase
    let reduced = true
''' + span("indicatorBase","take",518,524) + span("indicatorCenter","take",528,543) + r'''
final class CountdownInput: ObservableObject {
    @Published var seconds: Int
    init(_ value: Int) { seconds = value }
}
struct RunningDial: View {
    @ObservedObject var input: CountdownInput
    var body: some View {
        let seconds = input.seconds
''' + span("runningDial","count",91,93) + r'''
    }
}
@main @MainActor
struct Probe {
    static let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static func write(_ bytes: Data, _ key: String) throws {
        try bytes.write(to: out.appendingPathComponent(key), options: .withoutOverwriting)
    }
    static func png(_ bitmap: NSBitmapImageRep, _ name: String, _ factor: Int) throws {
        guard let bytes = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try write(bytes, "\(name).\(factor)x.png")
    }
    static func image<V: View>(_ view: V, _ name: String, _ scheme: ColorScheme) throws {
        for k in [1,2] {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme,scheme))
            renderer.scale = CGFloat(k)
            guard let data = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
            try png(NSBitmapImageRep(cgImage:data),name,k)
        }
    }
    static func layer(_ item: CALayer, _ name: String) throws {
        for k in [1,2] {
            let factor = CGFloat(k)
            let size = item.bounds.size
            item.contentsScale = factor
            item.sublayers?.forEach { $0.contentsScale = factor }
            guard let context = CGContext(data:nil, width:Int(size.width*factor), height:Int(size.height*factor),
                    bitsPerComponent:8, bytesPerRow:0, space:CGColorSpace(name:CGColorSpace.sRGB)!,
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw CocoaError(.fileWriteUnknown) }
            context.scaleBy(x:factor,y:factor)
            item.render(in:context)
            guard let data = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            try png(NSBitmapImageRep(cgImage:data),name,k)
        }
    }
    static func playhead(_ name: String, _ appearance: NSAppearance) throws -> [Command] {
        let knobLayer = CAShapeLayer(), knobDot = CALayer()
''' + span("playhead","head",252,273) + r'''
        appearance.performAsCurrentDrawingAppearance {
''' + span("playheadColor","head",295,297) + r'''
        }
        try layer(knobLayer,name)
        return Command.read(grip)
    }
    static func progress(_ name: String, _ appearance: NSAppearance) throws -> [Command] {
        let ring = ActivityRing.Ring(frame:CGRect(x:0,y:0,width:20,height:20))
        ring.appearance = appearance
        ring.show(color:NSColor(EditorTheme.recording), animated:false)
        ring.layout()
        guard let root = ring.layer, let arc = root.sublayers?.compactMap({ $0 as? CAShapeLayer }).first,
              let path = arc.path else { throw CocoaError(.fileWriteUnknown) }
        try layer(arc,name)
        return Command.read(path)
    }
    // Only this exact 36 pt or 26 pt synthetic view is captured. No screen API.
    static func sample<V: View>(_ view: V, name: String, side: Int, scheme: ColorScheme,
                                frames: Int, tick: (Double)->Void) throws {
        let r = NSRect(x:0,y:0,width:CGFloat(side),height:CGFloat(side))
        let window = NSWindow(contentRect:r,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.appearance = NSAppearance(named:scheme == .dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView:view.environment(\.colorScheme,scheme))
        host.frame = r
        window.contentView = host
        let start = CACurrentMediaTime()
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close() }
        var actual: [Double] = []
        for index in 0..<frames {
            try autoreleasepool {
                let target = start + Double(index)/30
                while CACurrentMediaTime() < target {
                    RunLoop.main.run(until:Date(timeIntervalSinceNow:min(0.01,max(0,target-CACurrentMediaTime()))))
                }
                let elapsed = CACurrentMediaTime() - start
                tick(elapsed)
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                host.displayIfNeeded()
                CATransaction.flush()
                actual.append(CACurrentMediaTime() - start)
                for factor in [1,2] {
                    guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side*factor,
                        pixelsHigh:side*factor,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,
                        isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)
                    else { throw CocoaError(.fileWriteUnknown) }
                    rep.size = r.size
                    host.cacheDisplay(in:host.bounds,to:rep)
                    try png(rep,"\(name).\(index)",factor)
                }
            }
        }
        try write(JSONEncoder().encode(actual),"\(name).timestamps.json")
    }
    static func main() throws {
        _ = NSApplication.shared
        print("Host reduceMotion =",NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        var commands:[String:[Command]] = [:]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for (scheme,name) in [(ColorScheme.light,"light"),(.dark,"dark")] {
            guard let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua) else {
                throw CocoaError(.fileWriteUnknown)
            }
            NSApp.appearance = appearance
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            commands["playhead"] = try playhead("playhead.\(name)",appearance)
            commands["arc"] = try progress("arc.\(name)",appearance)
            CATransaction.commit()
            for (phase,label) in [(RecorderTakeIndicator.Phase.preparing,"preparing"),(.live,"live"),
                                  (.paused,"paused"),(.finishing,"finishing")] {
                try image(IndicatorBacking(state:phase).frame(width:24,height:24),
                          "indicator.\(label).\(name)",scheme)
            }
            try sample(RecorderTakeIndicator(state:.live).frame(width:26,height:26),
                       name:"pulse.\(name)",side:26,scheme:scheme,frames:16) { _ in }
            for initial in [3,5] {
                for second in 1...initial {
                    try image(StandingDial(seconds:second,initial:initial),
                              "dial.\(initial).\(second).\(name)",scheme)
                }
                let input = CountdownInput(initial)
                try sample(RunningDial(input:input),name:"count.\(initial).\(name)",side:36,
                           scheme:scheme,frames:initial*30) { elapsed in
                    let second = max(1,initial-Int(elapsed))
                    if second != input.seconds { input.seconds = second }
                }
            }
            print("Captured",name)
        }
        try write(encoder.encode(commands),"indicators.json")
    }
}
'''
if unit.count("{") != unit.count("}"): raise SystemExit("Input span has changed")
(work/"Indicators.swift").write_text(unit,encoding="utf8")
meta = {"revision":"f57b46968b81fbf4bed287fe6e5ee68eb65639bc","files":dict(pins.values()),
        "spans":spans,"generatedSHA256":digest(unit.encode("utf8")),
        "method":"DogSC paths, native layers and complete rendered controls. Observed local clocks in *.timestamps.json."}
(work/"source.json").write_text(json.dumps(meta),encoding="utf8")
PY
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    -parse-as-library "$work/Indicators.swift" -o "$work/probe"
"$work/probe" "$out"
python3 -B - "$out" "$work" <<'PY'
import json,hashlib,sys
from pathlib import Path
out, work = map(Path,sys.argv[1:])
meta = json.loads((work/"source.json").read_bytes())
meta["sha256"] = {p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in out.iterdir() if p.is_file()}
if len(meta["sha256"]) != 1087: raise SystemExit("Incomplete frame inventory")
for k in ["light","dark"]:
    for prefix in ["count.3","count.5","pulse"]:
        for scale in [1,2]:
            hashes = {meta["sha256"][p.name] for p in out.glob(f"{prefix}.{k}.*.{scale}x.png")}
            print("Distinct rendered frames",prefix,k,scale,len(hashes))
(out/"manifest.json").write_text(json.dumps(meta,indent=2,sort_keys=True)+"\n",encoding="utf8")
print("Verified",len(meta["sha256"]),"assets")
PY

