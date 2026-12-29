// Independent XCTest driver. Each sample is evaluated by the original
// SwiftUI animation with a real AnimationContext supplied by its view host.
import SwiftUI
import AppKit
import Foundation
import RecorderCore
import XCTest
@testable import DogSCApp

private final class Table: @unchecked Sendable {
    static let shared = Table()
    static let rate = 480
    private let lock = NSLock()
    private var values = [String: [Double]]()
    private var active = Set<String>()

    func claim(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return active.insert(key).inserted
    }

    func put(_ key: String, _ vector: [Double]) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = vector
    }

    var snapshot: [String: [Double]] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private struct Probe: CustomAnimation {
    let key: String
    let upstream: Animation

    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        let distance = value.magnitudeSquared
        if distance > 0, Table.shared.claim(key) {
            var test = context
            var results = [Double]()
            for n in 0...(Table.rate * 2) {
                let moment = Double(n) / Double(Table.rate)
                guard let sample = upstream.animate(value: value, time: moment, context: &test) else {
                    results.append(1)
                    break
                }
                let separation = (value - sample).magnitudeSquared
                results.append((distance + sample.magnitudeSquared - separation) / (distance * 2))
            }
            Table.shared.put(key, results)
        }
        return upstream.animate(value: value, time: time, context: &context)
    }
}

@MainActor
private final class Trigger: ObservableObject {
    @Published var changed = false
}

private struct RunView: View {
    @ObservedObject var trigger: Trigger
    let probes: [Probe]

    var body: some View {
        VStack(spacing: 2) {
            ForEach(probes, id: \.key) { probe in
                Rectangle().fill(Color.blue)
                    .frame(width: 4, height: 4)
                    .offset(x: trigger.changed ? 16 : 0)
                    .animation(Animation(probe), value: trigger.changed)
            }
        }
        .frame(width: 80, height: 120)
    }
}

final class MotionViews: XCTestCase {
    @MainActor
    private var path: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["DOGSC_UI_OUT"]!, isDirectory: true)
    }

    @MainActor
    func testSwiftUISamples() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let inputs: [(String, Animation?)] = [
            ("contact", SpringMotion.contact),
            ("snappy", SpringMotion.snappy),
            ("standard", SpringMotion.standard),
            ("envelope", SpringMotion.envelope),
            ("wash", SpringMotion.wash),
            ("progress", SpringMotion.progress),
            ("fade", SpringMotion.fade),
            ("reflow", TimelineReflow.animation),
            ("hold", .easeInOut(duration: 0.19)),
            ("movement", .easeInOut(duration: 0.62)),
            ("canvasSleep", .easeInOut(duration: 0.26)),
            ("libraryEnter", .timingCurve(0.19, 0.78, 0.22, 1, duration: 0.18).delay(0.065)),
            ("timelineDrop", .timingCurve(0.18, 0.82, 0.26, 1, duration: 0.15)),
            ("overlayTracks", .timingCurve(0.2, 0, 0, 1, duration: 0.24))
        ]
        let probes: [Probe] = inputs.compactMap { item in
            item.1.map { Probe(key: item.0, upstream: $0) }
        }
        let trigger = Trigger()
        let host = NSHostingController(rootView: RunView(trigger: trigger, probes: probes))
        let window = NSPanel(contentRect: NSRect(x: 100, y: 150, width: 80, height: 120),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentViewController = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        host.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        trigger.changed = true
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(1100))
        let interval = SpringMotion.canvasMorphDuration
        let count = Int(ceil(Double(Table.rate) * interval))
        let curve = (0...count).map { index in
            SpringMotion.canvasMorphCurve.value(at: min(1.0, Double(index) / Double(Table.rate) / interval))
        }
        Table.shared.put("canvasMorph", curve)
        let records = Table.shared.snapshot
        let report: [String: Any] = ["hz": Table.rate, "reduced": SpringMotion.reducesMotion, "values": records]
        try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
            .write(to: path.appendingPathComponent("motion.json"))
        print("SwiftUI samples", records.mapValues { $0.count })
        XCTAssertFalse(SpringMotion.reducesMotion)
        for item in inputs {
            let samples = try XCTUnwrap(records[item.0], item.0)
            XCTAssertGreaterThan(samples.count, 10)
            XCTAssertEqual(samples.first ?? -1, 0, accuracy: 0.0001)
            XCTAssertEqual(samples.last ?? -1, 1, accuracy: 0.0001)
        }
    }

    @MainActor
    private func image<V: View>(_ view: V, _ width: CGFloat, _ height: CGFloat, _ scale: CGFloat,
                                _ dark: Bool, _ name: String) throws {
        let body = view.frame(width: width, height: height)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, scale)
        let renderer = ImageRenderer(content: body)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: width, height: height)
        renderer.isOpaque = false
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let filename = "\(name)-\(dark ? "dark" : "light")-\(Int(scale))x.png"
        try bytes.write(to: path.appendingPathComponent(filename), options: .withoutOverwriting)
    }

    @MainActor
    func testControls() throws {
        let app = NSApplication.shared
        let previous = app.appearance
        defer { app.appearance = previous }
        for dark in [false, true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for scale in [CGFloat(1), CGFloat(2)] {
                for on in [false, true] {
                    for hover in [false, true] {
                        for pressed in [false, true] {
                            let track = SkySwitchTrack(isOn: on, hovered: hover, pressed: pressed, focused: false)
                            let name = "toggle-\(on ? 1 : 0)-\(hover ? 1 : 0)-\(pressed ? 1 : 0)"
                            try image(track, 35, 22, scale, dark, name)
                        }
                    }
                }
                for pixels in 38...146 {
                    let w = CGFloat(pixels)
                    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    let thumb = EditorRaisedThumb(shape: shape).frame(width: w, height: 26)
                    try image(thumb, w+12, 38, scale, dark, "thumb-\(pixels)")
                }
                for pixels in [240, 242, 245, 246, 248, 250, 252, 258, 260, 262, 264, 265, 266, 268, 269, 270, 276, 280, 284, 286, 288, 289, 290, 292, 294, 296, 298, 300, 302, 304, 306, 310, 316, 320, 324, 330] {
                    let recess = RoundedRectangle(cornerRadius: 9, style: .continuous).fill(EditorTheme.inset)
                    try image(recess, CGFloat(pixels), 30, scale, dark, "track-\(pixels)")
                }
                for (index, preset) in OpeningSequencePreset.gallery.enumerated() {
                    for side in 74...105 {
                        let poster = EditorOpeningChoice(preset: preset, selected: false, select: {})
                        try image(poster, CGFloat(side), 84, scale, dark, "opening-\(index)-\(side)")
                    }
                }
            }
        }
    }
}
