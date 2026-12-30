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
        .frame(width: 80, height: max(240, CGFloat(probes.count * 6 + 8)))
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
            ("overlayTracks", .timingCurve(0.2, 0, 0, 1, duration: 0.24)),
            ("page", AppPageMotion.animation),
            ("monoOut", .easeOut(duration: 0.075)),
            ("barArrival", .easeOut(duration: 0.125)),
            ("barDown", .spring(response: 0.14, dampingFraction: 0.7)),
            ("barUp", .spring(response: 0.3, dampingFraction: 0.7)),
            ("cursor", .spring(response: 0.20, dampingFraction: 0.86)),
            ("crossfade", .easeOut(duration: 0.16)),
            ("hoverOut", .easeOut(duration: 0.14)),
            ("configIn", .easeOut(duration: 0.16).delay(0.08)),
            ("configOut", .easeOut(duration: 0.08)),
            ("level", .spring(response: 0.18, dampingFraction: 0.6)),
            ("landed", .easeOut(duration: 0.42)),
            ("prompter", .easeOut(duration: 0.15)),
            ("magneticSnap", .easeOut(duration: 0.23)),
            // CaptureAreaSelectionControls, CaptureWindowSelection, CaptureSelectionTransition and CaptureSources.
            ("areaPreset", .easeOut(duration: 0.26)),
            ("windowLock", .timingCurve(0.2,0.9,0.2,1,duration:0.16)),
            ("windowHover", .timingCurve(0.2,0.9,0.2,1,duration:0.21)),
            ("selectionIn", .easeOut(duration: 0.16)),
            ("capturePressed", .easeOut(duration: 0.09)),
            ("laneRemove", .easeIn(duration: 0.10)),
            // FirstUseTour.swift:499-530, 764-775, RecorderSurfaceStyle.swift:21.
            ("tourStep", .easeOut(duration: 0.145)),
            ("tourTransfer", .easeOut(duration: 0.25)),
            ("tourStart", .easeOut(duration: 0.3)),
            ("tourShade", .timingCurve(0.3, 0, 0.1, 1, duration: 0.36)),
            ("tourGlide", .interpolatingSpring(mass: RecorderMotion.settleSpring.mass,
                stiffness: RecorderMotion.settleSpring.stiffness, damping: RecorderMotion.settleSpring.damping)),
            // RecordingCompletionWindow.swift:225, 249 and 261.
            ("reviewIn", .timingCurve(0.22, 0.72, 0.18, 1, duration: 0.22)),
            // Default AppKit animation recorded in all six witnessed review trials.
            ("reviewInReduced", .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.14)),
            ("reviewOut", .easeIn(duration: 0.15)),
            ("reviewOutReduced", .easeIn(duration: 0.08)),
            // CaptureSelectionTransition.swift:82, CaptureWindowSelection.swift:821.
            ("selectionReveal", .easeOut(duration: 0.18))
        ]
        let probes: [Probe] = inputs.compactMap { item in
            item.1.map { Probe(key: item.0, upstream: $0) }
        }
        let trigger = Trigger()
        let host = NSHostingController(rootView: RunView(trigger: trigger, probes: probes))
        let window = NSPanel(contentRect: NSRect(x: 100, y: 150, width: 80,
                                                 height: max(240, CGFloat(probes.count * 6 + 8))),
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
        // CaptureAreaSelectionMotion.swift:11,34-37. This display-link
        // interpolation is also used when accepting a typed capture size.
        let area = AreaMotionProbe()
        let areaTimeline = (0...Int(ceil(Double(Table.rate)*area.seconds))).map { index in
            area.sample { Double(index)/Double(Table.rate) }
        }
        Table.shared.put("areaResize", areaTimeline)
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
    func testOriginalChoices() throws {
        let app = NSApplication.shared
        let old = AppLanguageSettings.shared.selection
        let previous = app.appearance
        defer {
            _ = AppLocalization.shared.apply(old)
            app.appearance = previous
        }
        for lang in ["zh", "en"] {
            _ = AppLocalization.shared.apply(lang == "en" ? .english : .simplifiedChinese)
            for dark in [false, true] {
                app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for scale in [CGFloat(1), CGFloat(2)] {
                    for option in ElementMotionCurve.allCases {
                        for state in ["selected","idle","hover"] {
                            let selected = state == "selected"
                            let name = option.editorSymbol
                            let title = HStack(spacing: 6) {
                                Group {
                                    if let kind = EditorToolbarIconSurface.lineIcon(for: name) {
                                        AppLineIcon(kind: kind, size: 13)
                                    } else {
                                        EditorSymbol(name, size: 13)
                                    }
                                }
                                .modifier(AppChoiceIconFeedback())
                                Text(appLocalized(option.editorTitle))
                            }
                            .modifier(AppChoiceContentFeedback())
                            .font(.appUI(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(state == "idle" ? EditorTheme.secondaryText : EditorTheme.primaryText)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            for width in [78,85,89,94,112] {
                                try image(title, CGFloat(width), 26, scale, dark,
                                    "timing-\(lang)-\(option.rawValue)-\(state)-\(width)")
                            }
                        }
                    }
                    for (index, preset) in OpeningSequencePreset.gallery.enumerated() {
                        for selected in [false,true] {
                            for side in [78,79,84,85,86,87,88,89,90,91,92,93,94,96,98,102,110,118,126,134,144] {
                                let card = EditorOpeningChoice(preset: preset, selected: selected, select: {})
                                let state = selected ? "on" : "off"
                                try image(card, CGFloat(side), 73, scale, dark,
                                          "choice-\(lang)-\(index)-\(state)-\(side)")
                            }
                        }
                    }
                }
            }
        }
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

import CryptoKit
import CoreImage

private struct SwitchHost: View {
    @ObservedObject var trigger: Trigger
    let dark: Bool
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<4) { index in
                SkySwitchTrack(isOn: index % 2 == 0 ? trigger.changed : !trigger.changed,
                               hovered: index >= 2, focused: false)
                    .frame(width: 35, height: 22)
            }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

extension MotionViews {
    @MainActor
    func testOriginalSwitch() async throws {
        let app = NSApplication.shared
        let old = app.appearance
        defer { app.appearance = old }
        for dark in [false,true] {
            let name = dark ? "dark" : "light"
            let folder = path.appendingPathComponent("switch2-\(name)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let trigger = Trigger()
            let host = NSHostingController(rootView: SwitchHost(trigger: trigger, dark: dark))
            let window = NSPanel(contentRect: NSRect(x: 220,y: 300,width: 35,height: 88),
                                 styleMask: [.borderless],backing: .buffered,defer: false)
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.isOpaque = false
            window.hasShadow = false
            window.backgroundColor = .clear
            window.contentViewController = host
            window.orderFrontRegardless()
            defer { window.orderOut(nil); window.close() }
            host.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(260))
            let box = host.view.bounds
            var result: [(Double,NSBitmapImageRep)] = []
            func doubleBitmap() throws -> NSBitmapImageRep {
                let buffer = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:70,pixelsHigh:176,
                                bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                                colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
                buffer.size=box.size
                return buffer
            }
            let before = try doubleBitmap()
            host.view.cacheDisplay(in: box, to: before)
            result.append((0,before))
            let zero = CACurrentMediaTime()
            trigger.changed = true
            while CACurrentMediaTime()-zero < 0.30 {
                try await Task.sleep(for: .milliseconds(4))
                let bitmap = try doubleBitmap()
                host.view.cacheDisplay(in: box, to: bitmap)
                result.append((CACurrentMediaTime()-zero,bitmap))
            }
            var times = [Double]()
            for (index,pair) in result.enumerated() {
                let data = try XCTUnwrap(pair.1.representation(using: .png, properties: [:]))
                try data.write(to: folder.appendingPathComponent("\(index).png"))
                times.append(pair.0)
            }
            try JSONEncoder().encode(times).write(to: folder.appendingPathComponent("times.json"))
        }
    }

    @MainActor
    func testInteractionPCMHashes() throws {
        var output = [String:String]()
        for channel in InteractionSoundChannel.allCases {
            for choice in channel.choices {
                let key: String
                switch choice {
                case let .motion(m): key = m.rawValue
                case let .click(c): key = c.rawValue
                case let .typing(t): key = t.rawValue
                }
                let sample = try InteractionAuditionSample(choice)
                let digest = SHA256.hash(data: sample.data.dropFirst(44))
                output[key] = digest.map { String(format: "%02x", $0) }.joined()
            }
        }
        try JSONEncoder().encode(output).write(to: path.appendingPathComponent("auditions.json"))
    }

    @MainActor
    func testEditorialOpening() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let input = try XCTUnwrap(CIImage(contentsOf: root.appendingPathComponent("Resources/AppIconMaster.png")))
        let extent = CGRect(x: 0,y: 0,width: 640,height: 360)
        let picture = input.transformed(by: CGAffineTransform(scaleX: 360/input.extent.width,y: 360/input.extent.height))
            .transformed(by: CGAffineTransform(translationX: 140, y: 0))
            .composited(over: CIImage(color: CIColor(red: 0.31,green: 0.57,blue: 0.73)).cropped(to: extent))
        let context = CIContext()
        let folder = path.appendingPathComponent("opening")
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories:true)
        func save(_ image: CIImage, _ file: String) throws {
            let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            try context.writePNGRepresentation(of:image,to:folder.appendingPathComponent(file+".png"),format:.RGBA8,colorSpace:rgb)
        }
        try save(picture, "input")
        let focus = NormalizedPoint(x:0.32,y:0.43)
        for (index,kind) in OpeningSequencePreset.gallery.enumerated() {
            let settings = OpeningSequence(isEnabled:true,preset:kind,headline:"DogSC 画面",duration:1.5)
            for step in 0..<15 {
                let time = Double(step) / 10
                let layer = try XCTUnwrap(FrameOpening(sequence:settings,time:time,focus:focus))
                let output = SharedFrameRenderer.renderOpening(picture,layer,extent:extent)
                try save(output,"preset-\(index)-\(step)")
            }
        }
    }
}
