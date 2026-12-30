// Render blank small controls using public SDKs in this temporary window.
// No input events, project files, external windows, or preference changes.
import AppKit
import CoreText
import SwiftUI

// Measure the EditorTimelineOverview survey pulse with a synthetic value
// transition. SwiftUI evaluates the actual system animation.
private final class PulseMeasurement: @unchecked Sendable {
    static let shared = PulseMeasurement()
    private let lock = NSLock()
    private var samples = [Double]()
    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
    func sample<V: VectorArithmetic>(_ change: V, _ animation: Animation, _ context: AnimationContext<V>) {
        lock.lock()
        defer { lock.unlock() }
        let d = change.magnitudeSquared
        guard d > 0, samples.isEmpty else { return }
        var test = context
        for i in 0 ... 600 {
            let seconds = Double(i)/480
            if let value = animation.animate(value: change, time: seconds, context: &test) {
                samples.append((d + value.magnitudeSquared - (change-value).magnitudeSquared)/(2*d))
            } else {
                if i == 600 { samples.append(1) }
                break
            }
        }
    }
}

private struct PulseClock: CustomAnimation {
    let original = Animation.easeOut(duration: 1.25)
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        PulseMeasurement.shared.sample(value, original, context)
        return original.animate(value: value, time: time, context: &context)
    }
}

@MainActor private final class PulseState: ObservableObject {
    @Published var settled = false
}

private struct PulseSample: View {
    @ObservedObject var state: PulseState
    var body: some View {
        Capsule().fill(Color.blue).frame(width: 100, height: 2.5)
            .opacity(state.settled ? 0.45 : 1)
            .animation(Animation(PulseClock()), value: state.settled)
    }
}

@MainActor private final class Measurement {
    var size = CGSize.zero
    var time = CGSize.zero
    var digits = CGSize.zero
    var longDigits: [String: CGFloat] = [:]
}

private struct SmallButton: View {
    let width: CGFloat
    let textLabel: Bool
    let dark: Bool
    let enabled: Bool
    let sample: Measurement

    var body: some View {
        Button {} label: {
            if textLabel {
                Text(verbatim: "还原所选").hidden()
            } else {
                Color.clear.frame(width: width, height: 12)
            }
        }
        .controlSize(.small)
        .disabled(!enabled)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { sample.size = $0 }
        .frame(width: 200, height: 48)
        .overlay {
            Text(verbatim: "00:00.00    3.0s")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .fixedSize()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { sample.time = $0 }
                .hidden()
            Text(verbatim: "0000000000000000")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .fixedSize()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { sample.digits = $0 }
                .hidden()
            ForEach([64, 128, 256], id: \.self) { count in
                Text(verbatim: String(repeating: "0", count: count))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sample.longDigits[String(count)] = $0 }
                    .hidden()
            }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

@main @MainActor private struct SmallButtonViews {
    private static func button(in view: NSView) -> NSButton? {
        if let result = view as? NSButton { return result }
        for child in view.subviews {
            if let result = button(in: child) { return result }
        }
        return nil
    }

    private static func png(_ view: NSView, _ scale: Int, _ file: URL) throws {
        let rect = view.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width) * scale,
                pixelsHigh: Int(rect.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0) else { throw CocoaError(.fileWriteUnknown) }
        rep.size = rect.size
        view.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: file, options: .withoutOverwriting)
    }

    private static func monoMetrics(_ size: CGFloat = 10.5) -> [String: Double] {
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
        var values: [String: Double] = [:]
        for count in [1, 16, 64, 128, 256] {
            let row = NSAttributedString(string: String(repeating: "0", count: count),
                                         attributes: [.font: font])
            let line = CTLineCreateWithAttributedString(row)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            values[String(count)] = width
            if count == 1 {
                // Read only the advance of the zero in this synthetic line.
                if let runs = CTLineGetGlyphRuns(line) as? [CTRun], let run = runs.first {
                    var advance = CGSize.zero
                    CTRunGetAdvances(run, CFRange(location: 0, length: 1), &advance)
                    values["advance"] = Double(advance.width)
                }
            }
        }
        return values
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                guard let dest = CommandLine.arguments.dropFirst().last, !dest.isEmpty else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try await Task.sleep(for: .milliseconds(180))
                try await collect(URL(fileURLWithPath: dest, isDirectory: true))
                app.terminate(nil)
            } catch {
                // The launcher checks for buttons.json, written last.
                print("Small button capture failed.")
                app.terminate(nil)
            }
        }
        app.run()
    }

    private static func collect(_ folder: URL) async throws {
        let frame = NSRect(x: 0, y: 0, width: 200, height: 48)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isRestorable = false
        window.animationBehavior = .none
        window.colorSpace = .sRGB
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        let typographic = monoMetrics()
        let state = PulseState()
        let host = NSHostingView(rootView: PulseSample(state: state))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(180))
        state.settled = true
        host.layoutSubtreeIfNeeded()
        for _ in 0..<150 {
            if !PulseMeasurement.shared.values.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let pulse = try JSONSerialization.data(withJSONObject: PulseMeasurement.shared.values)
        try pulse.write(to: folder.appendingPathComponent("survey-pulse.json"), options: .withoutOverwriting)
        // A clock in the source viewer and dynamic time/count suffixes in
        // timeline badges. These are synthetic strings and measurements only.
        let digits = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        var samples: [String: [CGFloat]] = [:]
        for value in ["0", "00", "000", "0000", "1", "0123456789", "A", "‹ A", "A ›",
                      "A  00:00", "A  00:00:00", "A  00:00 ›", "A  0/0", "A  00/00",
                      "A 0", "A 01", "A 012", "A 0123", "A 01234", "A 012345"] {
            let box = NSAttributedString(string: value, attributes: [.font: digits]).size()
            samples[value] = [box.width, box.height]
        }
        let numeric: [String: Any] = ["mono14": monoMetrics(14), "digits10.5": samples]
        let measures = try JSONSerialization.data(withJSONObject: numeric, options: [.sortedKeys])
        try measures.write(to: folder.appendingPathComponent("numeric.json"), options: .withoutOverwriting)
        var rows = [[String: Any]]()
        for dark in [false, true] {
            let scheme = dark ? "dark" : "light"
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for enabled in [true, false] {
                // Only the SwiftUI automatic button is a reference for the
                // natural size. NSButton samples use the known 64x18 layout
                // from the official release to compare public bezel artwork.
                for family in ["swiftui", "text", "push", "roundRect", "regularSquare", "pushCell"] {
                    let sample = Measurement()
                    let view: NSView
                    if family == "swiftui" || family == "text" {
                        view = NSHostingView(rootView: SmallButton(width: 44,
                            textLabel: family == "text", dark: dark, enabled: enabled, sample: sample))
                    } else {
                        view = NSView(frame: frame)
                        let bezel = NSButton(title: "", target: nil, action: nil)
                        bezel.controlSize = .small
                        bezel.bezelStyle = family == "roundRect" ? .roundRect :
                            (family == "regularSquare" ? .regularSquare : .rounded)
                        bezel.isEnabled = enabled
                        bezel.focusRingType = .none
                        let target = NSRect(x: 68, y: 15, width: 64, height: 18)
                        let inset = bezel.alignmentRectInsets
                        bezel.frame = family == "pushCell" ? target :
                            NSRect(x: target.minX - inset.left, y: target.minY - inset.bottom,
                                   width: target.width + inset.left + inset.right,
                                   height: target.height + inset.bottom + inset.top)
                        sample.size = bezel.frame.size
                        view.addSubview(bezel)
                    }
                    view.frame = frame
                    window.contentView = view
                    window.setContentSize(frame.size)
                    window.makeFirstResponder(nil)
                    view.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    try await Task.sleep(for: .milliseconds(155))
                    let control = button(in: view)
                    for pressed in [false, true] {
                        if pressed && (!enabled || control == nil) { continue }
                        if let control {
                            control.cell?.isHighlighted = pressed
                            control.needsDisplay = true
                        }
                        view.needsDisplay = true
                        window.displayIfNeeded()
                        let state = enabled ? (pressed ? "press" : "idle") : "disabled"
                        let stem = "small-\(scheme)-\(family)-\(state)"
                        for scale in [1, 2] {
                            let name = "\(stem)-\(scale)x.png"
                            try png(view, scale, folder.appendingPathComponent(name))
                            rows.append(["file": name, "scale": scale, "state": state, "theme": scheme,
                                "size": [sample.size.width, sample.size.height], "family": family,
                                "monoTime": [sample.time.width, sample.time.height],
                                "monoDigits": [sample.digits.width, sample.digits.height],
                                "monoLong": sample.longDigits, "coreText": typographic,
                                "active": window.isKeyWindow, "highlighted": control?.cell?.isHighlighted ?? false])
                        }
                    }
                }
            }
        }
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted])
        try data.write(to: folder.appendingPathComponent("buttons.json"), options: .withoutOverwriting)
        print("Small button samples: \(rows.count)")
    }
}

