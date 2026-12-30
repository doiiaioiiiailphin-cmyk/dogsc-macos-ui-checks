// Independent UI test. The only events are in-memory timeline model values.
// The only capturable window is the borderless, noninteractive panel created here.
import AppKit
import CoreText
import QuartzCore
import RecorderCore
@preconcurrency import ScreenCaptureKit
import XCTest
@testable import DogSCApp

private typealias InkRecord = [String: Any]
private typealias InkSpan = AgentTimelineWork.Span
private typealias InkProjection = AgentTimelineLayout.Projection

@MainActor private final class InkSurface: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor private final class InkSample {
    let name: String
    let event: AgentTimelineWork
    let cue: AgentTimelineCue
    let projection: InkProjection
    let offset: CGFloat
    let bounds: CGRect

    init(_ name: String, _ method: String, _ spans: [InkSpan], _ target: EditorSelection? = nil,
         commit: Bool = false, processed: Int? = nil, offset: Double = 0,
         width: CGFloat = 460, height: CGFloat = 190, hidden: Bool = false) throws {
        self.name = name
        let turn = UUID(uuidString: "52F65429-565F-43D6-B046-3D8EF3B7AF7B")!
        let call = UUID(uuidString: "98409F4E-2171-4B1D-9EFB-B4730CE5192E")!
        let duration = 99_999.0
        let revision: UInt64 = 41
        let pointsPerSecond: CGFloat = 16
        var work = AgentTimelineWork(turn: turn, call: call, method: method, duration: duration,
                                     phase: commit ? .succeeded : .resolved, spans: spans)
        work.revision = revision
        if let target { work.targets = [target] }
        work.processedCuts = processed
        if commit {
            work.commit = .init(revision: revision + 1, duration: duration, spans: spans)
        }
        event = work
        let resolved = try XCTUnwrap(AgentTimelineCue(work))
        cue = resolved
        // Positions and path clipping belong to the shipping layout, including
        // targets above/below the ruler and the collapsed-track fallback.
        var layout = AgentTimelineLayout(revision: resolved.revision, duration: duration,
            documentWidth: CGFloat(duration) * pointsPerSecond, ruler: 42,
            primaryTop: 79, primaryHeight: 65, subtitleHeight: hidden ? nil : 37,
            waveformOnly: false)
        layout.tracks = [
            .init(kind: .post(.subtitles), top: 42, rowHeight: 37),
            .init(kind: .zoom, top: 144, rowHeight: 38),
            .init(kind: .screenMotion, top: 144, rowHeight: 38)
        ]
        if let target, !hidden, let span = spans.first {
            func row(_ id: UUID, _ kind: EditorOverlayTimelineKind, at y: CGFloat) {
                let clip = TimelineOverlayClip(id: id, timing: .init(startTime: span.start,
                    duration: max(0.1, span.end - span.start)), title: "Fixture", kind: kind, layerIndex: 0)
                layout.tracks.append(.init(kind: .post(clip.lane), top: y, rowHeight: 40,
                                           rows: [EditorTimelineOverlayRow([clip])]))
            }
            switch target {
            case .audioClip(let id): row(id, .audio, at: 145)
            case .animation(let id): row(id, .animation, at: 42)
            case .sticker(let id): row(id, .sticker, at: 42)
            case .videoClip(let id): row(id, .video, at: 42)
            case .mosaic(let id): row(id, .mosaic, at: 145)
            default: break
            }
        }
        let dx = CGFloat(offset) * pointsPerSecond
        self.offset = dx
        self.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        projection = try XCTUnwrap(layout.project(resolved, width: width, offset: dx))
    }

    static func fixtures() throws -> [InkSample] {
        let id = UUID(uuidString: "24B7B43E-B3F7-4443-BAAA-999DC359CC29")!
        func point(_ sec: Double) -> [InkSpan] { [.init(start: sec, end: sec)] }
        let middle = [InkSpan(start: 9, end: 16)]
        let samples = [3.0, 12.125, 23].map { InkSpan(start: $0, end: $0) }
        let many = (1...12).map { InkSpan(start: Double($0) * 2, end: Double($0) * 2 + 1) }
        let times = many.map { InkSpan(start: $0.start, end: $0.start) }
        return try [
            InkSample("prepare", "audio.prepare", middle),
            InkSample("listen", "audio.transcribe", middle),
            InkSample("listen-many", "audio.analyzeEdits", many),
            InkSample("inspect", "canvas.snapshot", point(7.75)),
            InkSample("minute", "canvas.snapshot", point(632.7), offset: 621),
            InkSample("hour", "canvas.snapshot", point(3723), offset: 3708),
            InkSample("hour-long", "canvas.snapshot", point(36123.99), offset: 36102),
            InkSample("inspect-three", "canvas.review", samples),
            InkSample("inspect-twelve", "canvas.review", times),
            InkSample("inspect-right", "canvas.snapshot", point(28)),
            InkSample("preview", "audio.previewCuts", middle),
            InkSample("preview-many", "audio.previewCuts", many),
            InkSample("cut", "timeline.cut", middle),
            InkSample("batch-zero", "timeline.cut", many, processed: 0),
            InkSample("batch-four", "timeline.cut", many, processed: 4),
            InkSample("batch-ten", "timeline.cut", many, processed: 10),
            InkSample("join", "timeline.cut", point(9), commit: true),
            InkSample("join-many", "timeline.cut", times, commit: true),
            InkSample("captions-review", "subtitles.set", middle),
            InkSample("captions", "subtitles.set", middle, commit: true),
            InkSample("captions-many", "subtitles.fromWords", many, commit: true),
            InkSample("captions-folded", "subtitles.set", middle, commit: true, hidden: true),
            InkSample("correction", "subtitles.alignToSpeech", middle, commit: true),
            InkSample("clip", "timeline.inspect", middle, .sticker(id)),
            InkSample("clip-hidden", "timeline.inspect", middle, .sticker(id), hidden: true),
            InkSample("audio", "timeline.addAudio", middle, .audioClip(id), commit: true),
            InkSample("video", "timeline.addVideo", middle, .videoClip(id), commit: true),
            InkSample("sticker", "timeline.addSticker", middle, .sticker(id), commit: true),
            InkSample("motion", "html.create", middle, .animation(id), commit: true),
            InkSample("highlight", "highlight.add", middle, .mosaic(id), commit: true),
            InkSample("zoom", "zoom.add", middle, .zoom(id), commit: true),
            InkSample("screen-motion", "motion3d.add", middle, .screenMotion(id), commit: true),
            InkSample("insert", "timeline.insertBlack", middle, .primarySegment(id), commit: true),
            InkSample("update", "timeline.update", middle, .sticker(id), commit: true),
            InkSample("update-many", "timeline.update", many, commit: true),
            InkSample("remove", "timeline.remove", middle, commit: true),
            InkSample("remove-many", "timeline.remove", many, commit: true),
            InkSample("left", "canvas.snapshot", point(61), offset: 180),
            InkSample("right", "canvas.snapshot", point(3672)),
            InkSample("left-clip", "timeline.addSticker", middle, .sticker(id), commit: true, offset: 30),
            InkSample("right-cut", "timeline.cut", point(71), commit: true),
            InkSample("narrow", "canvas.snapshot", point(1), width: 82),
            InkSample("no-badge", "canvas.snapshot", point(1), width: 52)
        ]
    }
}

@MainActor private enum InkReadout {
    static func box(_ r: CGRect) -> [CGFloat] { [r.origin.x, r.origin.y, r.width, r.height] }
    static func point(_ p: CGPoint) -> [CGFloat] { [p.x, p.y] }

    static func color(_ c: CGColor?) -> [CGFloat] {
        guard let c, let rgb = NSColor(cgColor: c)?.usingColorSpace(.sRGB) else { return [] }
        return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
    }

    static func path(_ path: CGPath?) -> [[CGFloat]] {
        var result = [[CGFloat]]()
        path?.applyWithBlock { ptr in
            let e = ptr.pointee
            let count: Int
            switch e.type {
            case .moveToPoint, .addLineToPoint: count = 1
            case .addQuadCurveToPoint: count = 2
            case .addCurveToPoint: count = 3
            case .closeSubpath: count = 0
            @unknown default: return
            }
            var row: [CGFloat] = [CGFloat(e.type.rawValue)]
            for i in 0..<count { row += [e.points[i].x, e.points[i].y] }
            result.append(row)
        }
        return result
    }

    static func curve(_ f: CAMediaTimingFunction?) -> [Float] {
        guard let f else { return [] }
        var out = [Float]()
        for index in 1...2 {
            var values: [Float] = [0,0]
            f.getControlPoint(at: index, values: &values)
            out += values
        }
        return out
    }

    static func value(_ item: Any?) -> Any {
        if let n = item as? NSNumber { return n }
        if let a = item as? [NSNumber] { return a }
        if let p = item as? CGPoint { return point(p) }
        if let v = item as? NSValue, String(cString: v.objCType).contains("Point") {
            return point(v.pointValue)
        }
        return NSNull()
    }

    static func animation(_ source: CAAnimation, on layer: CALayer, since start: Double) -> InkRecord {
        let delay = source.beginTime == 0 ? 0 : source.beginTime - layer.convertTime(start, from: nil)
        var r: InkRecord = ["delay": delay, "duration": source.duration,
            "curve": curve(source.timingFunction), "fill": source.fillMode.rawValue]
        if let basic = source as? CABasicAnimation {
            r["keyPath"] = basic.keyPath
            r["from"] = value(basic.fromValue)
            r["to"] = value(basic.toValue)
        }
        if let key = source as? CAKeyframeAnimation {
            r["keyPath"] = key.keyPath
            r["values"] = (key.values ?? []).map { value($0) }
            r["times"] = key.keyTimes
            r["curves"] = key.timingFunctions?.map { curve($0) }
            r["calculation"] = key.calculationMode.rawValue
        }
        return r
    }

    static func labels(_ text: CATextLayer, parent: CALayer?) -> InkRecord {
        var info: InkRecord = ["frame": box(text.frame), "bounds": box(text.bounds),
            "position": point(text.position), "scale": text.contentsScale,
            "alignment": text.alignmentMode.rawValue, "truncation": text.truncationMode.rawValue]
        if let parent {
            info["tag"] = box(parent.frame)
            info["tagBounds"] = box(parent.bounds)
            info["tagPosition"] = point(parent.position)
            info["tagHidden"] = parent.isHidden
        }
        if let string = text.string as? NSAttributedString, string.length > 0 {
            info["text"] = string.string
            let size = string.size()
            info["size"] = [size.width, size.height]
            if let font = string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
                info["pointSize"] = font.pointSize
                info["ascender"] = font.ascender
                info["descender"] = font.descender
                info["leading"] = font.leading
                info["capHeight"] = font.capHeight
                info["xHeight"] = font.xHeight
                if let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey:Any],
                   let weight = traits[.weight] as? NSNumber {
                    info["weight"] = weight
                }
            }
            if let ink = string.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor {
                info["rgba"] = color(ink.cgColor)
            }
        }
        return info
    }

    static func nodes(_ parent: CALayer, start: Double, live: Bool = false) -> [InkRecord] {
        var output: [InkRecord] = []
        @MainActor func read(_ layer: CALayer, _ address: String, _ owner: CALayer?) {
            let current = live ? layer.presentation() ?? layer : layer
            let a = current.affineTransform()
            var row: InkRecord = ["path": address, "frame": box(current.frame), "bounds": box(current.bounds),
                "position": point(current.position), "opacity": current.opacity, "hidden": current.isHidden,
                "affine": [a.a,a.b,a.c,a.d,a.tx,a.ty]]
            if !live {
                row["anchor"] = point(layer.anchorPoint)
                row["scale"] = layer.contentsScale
                row["background"] = color(layer.backgroundColor)
                row["corner"] = layer.cornerRadius
                row["cornerCurve"] = layer.cornerCurve.rawValue
                row["borderWidth"] = layer.borderWidth
                row["border"] = color(layer.borderColor)
                row["shadowRadius"] = layer.shadowRadius
                row["shadowOffset"] = [layer.shadowOffset.width, layer.shadowOffset.height]
                row["shadowOpacity"] = layer.shadowOpacity
                row["shadowColor"] = color(layer.shadowColor)
                if layer.shadowPath != nil { row["shadowPath"] = path(layer.shadowPath) }
                if let shape = layer as? CAShapeLayer {
                    row["shape"] = path(shape.path)
                    row["stroke"] = color(shape.strokeColor)
                    row["fill"] = color(shape.fillColor)
                    row["width"] = shape.lineWidth
                    row["join"] = shape.lineJoin.rawValue
                    row["cap"] = shape.lineCap.rawValue
                    row["dash"] = shape.lineDashPattern
                } else if let text = layer as? CATextLayer {
                    row["label"] = labels(text, parent: owner)
                } else if let gradient = layer as? CAGradientLayer {
                    if let colors = gradient.colors as? [CGColor] { row["colors"] = colors.map { color($0) } }
                    row["start"] = point(gradient.startPoint)
                    row["end"] = point(gradient.endPoint)
                }
                var animations: InkRecord = [:]
                for key in layer.animationKeys() ?? [] {
                    guard let ani = layer.animation(forKey: key) else { continue }
                    animations[key] = animation(ani, on: layer, since: start)
                }
                if !animations.isEmpty { row["animations"] = animations }
            } else {
                row["observed"] = layer.presentation() != nil
            }
            output.append(row)
            if let mask = layer.mask { read(mask, address + ".mask", layer) }
            for (i, sublayer) in (layer.sublayers ?? []).enumerated() {
                read(sublayer, address + "." + String(i), layer)
            }
        }
        for (index, layer) in (parent.sublayers ?? []).enumerated() { read(layer, String(index), parent) }
        return output
    }

    static func projection(_ item: InkSample) -> InkRecord {
        var row: InkRecord = ["rects": item.projection.rects.map { box($0) },
            "tip": point(item.projection.tip), "reviewStops": item.projection.reviewStops,
            "offset": item.offset, "bounds": box(item.bounds), "pointsPerSecond": 16,
            "kind": String(describing: item.cue.kind), "method": item.event.method,
            "committed": item.cue.kind.isCommit, "revision": item.cue.revision,
            "spans": item.cue.spans.map { [$0.start, $0.end] }]
        row["batchTotal"] = item.cue.batchTotal
        row["completedCuts"] = item.cue.completedCuts
        row["dragFrom"] = item.projection.dragFrom
        switch item.projection.edge {
        case .left(let t): row["edge"] = "left"; row["edgeTime"] = t
        case .right(let t): row["edge"] = "right"; row["edgeTime"] = t
        case nil: break
        }
        return row
    }

    static func model(_ layer: CALayer, scale: Int) throws -> CGImage {
        let width = Int(layer.bounds.width) * scale
        let height = Int(layer.bounds.height) * scale
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width*4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        layer.render(in: ctx)
        return try XCTUnwrap(ctx.makeImage())
    }

    static func save(_ image: CGImage, at url: URL) throws {
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: url, options: .withoutOverwriting)
    }

    static func write(_ object: Any, at url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: url, options: .withoutOverwriting)
    }
}

// The fallback is a separately named render of the same layer, never a
// photograph of another process or of any part of the desktop.
@MainActor private final class InkFixture {
    let panel: NSPanel
    let surface: InkSurface
    let backingLayer: CALayer
    let scale: Int
    private let appearance: NSAppearance
    private var target: SCWindow?

    init(scale: Int, dark: Bool) throws {
        self.scale = scale
        let style = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
        self.appearance = style
        let frame = NSRect(x: 32, y: 80, width: 460 * scale, height: 190 * scale)
        let view = InkSurface(frame: .init(origin: .zero, size: frame.size))
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        self.panel = window
        self.surface = view
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.isOpaque = false
        window.hasShadow = false
        window.backgroundColor = .clear
        window.appearance = style
        window.contentView = view
        view.appearance = style
        view.wantsLayer = true
        let layer = try XCTUnwrap(view.layer)
        self.backingLayer = layer
        layer.masksToBounds = true
        window.orderFrontRegardless()
        window.displayIfNeeded()
    }

    func open() async throws {
        try await Task.sleep(for: .milliseconds(100))
        guard panel.isVisible, CGPreflightScreenCaptureAccess() else { return }
        let id = CGWindowID(panel.windowNumber)
        let own = ProcessInfo.processInfo.processIdentifier
        let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        target = content?.windows.first { $0.windowID == id && $0.owningApplication?.processID == own }
    }

    func foreground() async -> CGImage? {
        guard let target, panel.isVisible, panel.contentView === surface,
              target.windowID == CGWindowID(panel.windowNumber),
              target.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        else { return nil }
        let key = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        config.width = Int(surface.bounds.width)
        config.height = Int(surface.bounds.height)
        config.captureResolution = .best
        config.showsCursor = false
        config.capturesAudio = false
        if #available(macOS 14.2, *) { config.includeChildWindows = false }
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        let result = try? await SCScreenshotManager.captureImage(contentFilter: key, configuration: config)
        guard panel.isVisible, panel.contentView === surface,
              target.windowID == CGWindowID(panel.windowNumber), result?.width == config.width,
              result?.height == config.height else { return nil }
        return result
    }

    func present(_ item: InkSample, layer: CALayer, ink: AgentTimelineInk, animate: Bool) -> Double {
        let start = CACurrentMediaTime()
        appearance.performAsCurrentDrawingAppearance {
            ink.present(item.cue, projection: item.projection, bounds: layer.bounds,
                        scale: CGFloat(scale), animate: animate)
        }
        CATransaction.flush()
        return start
    }

    func canvas(_ item: InkSample) -> CALayer {
        let layer = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.anchorPoint = .zero
        layer.position = .zero
        layer.bounds = item.bounds
        layer.contentsScale = CGFloat(scale)
        layer.masksToBounds = true
        layer.setAffineTransform(CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
        backingLayer.addSublayer(layer)
        CATransaction.commit()
        return layer
    }

    func sample(_ item: InkSample, group: String, destination: URL, measureLive: Bool) async throws -> InkRecord {
        let layer = canvas(item)
        defer { layer.removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let ink = AgentTimelineInk(parent: layer)
        CATransaction.commit()
        let base = group + "-" + item.name
        let url = destination.appendingPathComponent(base)
        // Read timing keys immediately from the actual animations created by
        // present(). A separate stable paint provides the reduced-motion image.
        let start = present(item, layer: layer, ink: ink, animate: true)
        let animations = InkReadout.nodes(layer, start: start)
        var info = InkReadout.projection(item)
        info["case"] = item.name
        info["scale"] = scale
        info["windowSize"] = [Int(surface.bounds.width), Int(surface.bounds.height)]
        info["animated"] = animations
        if measureLive {
            var frames = [InkRecord]()
            while CACurrentMediaTime() - start < 0.94 && frames.count < 100 {
                try await Task.sleep(for: .milliseconds(14))
                let t = CACurrentMediaTime() - start
                let nodes = InkReadout.nodes(layer, start: start, live: true)
                frames.append(["seconds": t, "layers": nodes])
            }
            info["frames"] = frames
            XCTAssertFalse(frames.isEmpty)
        }
        // hide() resets all effects through the original implementation.
        ink.hide(immediately: true)
        let finalStart = present(item, layer: layer, ink: ink, animate: false)
        surface.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(75))
        let layers = InkReadout.nodes(layer, start: finalStart)
        info["layers"] = layers
        let labels = layers.compactMap { $0["label"] as? InkRecord }
        let label = try XCTUnwrap(labels.first)
        XCTAssertEqual(labels.count, 1)
        XCTAssertNotNil(label["text"])
        XCTAssertNotNil(label["pointSize"])
        let model = try InkReadout.model(layer, scale: scale)
        let rendered = base + "-layer.png"
        try InkReadout.save(model, at: destination.appendingPathComponent(rendered))
        info["modelImage"] = rendered
        var row = label
        row["group"] = group
        row["case"] = item.name
        row["projection"] = InkReadout.projection(item)
        row["modelImage"] = rendered
        if let image = await foreground() {
            let name = base + "-window.png"
            try InkReadout.save(image, at: destination.appendingPathComponent(name))
            info["windowImage"] = name
            row["windowImage"] = name
        }
        try InkReadout.write(info, at: url.appendingPathExtension("json"))
        return row
    }

    func transitions(_ items: [InkSample], key: String, destination: URL) async throws {
        let layer = canvas(items[0])
        defer { layer.removeFromSuperlayer() }
        let ink = AgentTimelineInk(parent: layer)
        var observations = [InkRecord]()
        for name in ["inspect", "inspect-right", "left", "cut", "join", "right"] {
            let item = try XCTUnwrap(items.first { $0.name == name })
            if name == "join" {
                let time = CACurrentMediaTime()
                ink.hide(immediately: true, handoff: true)
                CATransaction.flush()
                observations.append(["case":"handoff", "layers":InkReadout.nodes(layer, start: time)])
                try await Task.sleep(for: .milliseconds(25))
            }
            let time = present(item, layer: layer, ink: ink, animate: true)
            let states = InkReadout.nodes(layer, start: time)
            try await Task.sleep(for: .milliseconds(95))
            observations.append(["case": name, "projection": InkReadout.projection(item),
                "layers": states, "seconds": CACurrentMediaTime() - time,
                "presentation": InkReadout.nodes(layer, start: time, live: true)])
        }
        let hide = CACurrentMediaTime()
        ink.hide(immediately: false)
        CATransaction.flush()
        observations.append(["case": "fade", "layers": InkReadout.nodes(layer, start: hide)])
        try InkReadout.write(observations, at: destination.appendingPathComponent(key + "-handoffs.json"))
    }
}

final class AgentTimelineViews: XCTestCase {
    // Render complete, isolated CATextLayer labels at their own backing scale.
    // Hold all digits constant per row, varying only the numeric value. The
    // resulting test plates let us compare arbitrary clocks, not just fixture
    // times. No font files or system configuration are collected.
    @MainActor private static func labels(_ records: [InkRecord], at output: URL) throws {
        let dest = output.appendingPathComponent("readouts", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        var entries = [InkRecord]()
        var used = Set<String>()
        let clocks = ["0:00","00:00","0:00:00","00:00:00","000:00:00"]
        let hosts = try [1, 2].map { try InkFixture(scale:$0, dark:false) }
        defer {
            for host in hosts {
                host.panel.orderOut(nil)
                host.panel.close()
            }
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        func snapshot(_ line: String, limit: CGFloat? = nil) throws {
            let key = line.map { $0.isNumber ? "#" : String($0) }.joined()
            let tag = key + "|" + String(Int(limit ?? 0))
            guard used.insert(tag).inserted else { return }
            let digits = key.contains("#")
            var widths = [CGFloat]()
            var cuts = [[CGFloat]]()
            let text = NSAttributedString(string: line, attributes: [.font:font])
            let box = text.size()
            let w = limit ?? (ceil(box.width) + 2)
            let h = ceil(box.height) + 1
            let count = digits ? 10 : 1
            let number = entries.count
            let ct = CTLineCreateWithAttributedString(text)
            let x = (w - box.width) / 2
            for (idx, ch) in key.utf16.enumerated() where ch == 35 {
                let left = x + CTLineGetOffsetForStringIndex(ct,idx,nil)
                let right = x + CTLineGetOffsetForStringIndex(ct,idx+1,nil)
                cuts.append([left,right])
            }
            for scale in [1,2] {
                let group = CALayer()
                group.bounds = CGRect(x:0,y:0,width:w,height:h * CGFloat(count))
                group.contentsScale = CGFloat(scale)
                group.anchorPoint = .zero
                group.position = .zero
                group.setAffineTransform(CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
                hosts[scale - 1].backingLayer.addSublayer(group)
                defer { group.removeFromSuperlayer() }
                for digit in 0..<count {
                    let v = key.replacingOccurrences(of:"#",with:String(digit))
                    let ink = NSAttributedString(string:v, attributes:[.font:font,.foregroundColor:NSColor.white])
                    let child = CATextLayer.timelineReadout()
                    child.string = ink
                    child.contentsScale = CGFloat(scale)
                    child.alignmentMode = .center
                    child.truncationMode = .end
                    child.frame = CGRect(x:0,y:h * CGFloat(digit),width:w,height:h)
                    group.addSublayer(child)
                    if scale == 1 { widths.append(ink.size().width) }
                }
                CATransaction.flush()
                let image = try InkReadout.model(group,scale:scale)
                let png = dest.appendingPathComponent("\(number)-\(scale)x.png")
                try InkReadout.save(image, at:png)
            }
            entries.append(["template":key,"frame":[w,h],"cuts":cuts,"index":number,
                            "count":count,"advances":widths,"limit":limit ?? 0])
        }
        for record in records {
            guard let title = record["text"] as? String,
                  let group = record["group"] as? String, group.hasSuffix("-light-1x") else { continue }
            let full = title.replacingOccurrences(of:"^[‹] | ›$",with:"",options:.regularExpression)
            let suffix = full.components(separatedBy:"  ")
            guard let action = suffix.first else { continue }
            if let box = record["frame"] as? [CGFloat],
               let measured = record["size"] as? [CGFloat], box[2] < ceil(measured[0])+2 {
                try snapshot(title,limit:box[2])
            }
            let dynamic = action.contains { $0.isNumber }
            for digits in 1...(dynamic ? 5 : 1) {
                let stem = action.replacingOccurrences(of:"[0-9]+",
                    with:String(repeating:"0",count:digits),options:.regularExpression)
                try snapshot(stem)
                if suffix.count == 2 && suffix[1].contains("/") {
                    for n in 1...5 {
                        for i in 1...n {
                            try snapshot(stem + "  " + String(repeating:"0",count:i) + "/" + String(repeating:"0",count:n))
                        }
                    }
                }
                for clock in clocks {
                    let timed = stem + "  " + clock
                    if suffix.last?.contains(":") == true { try snapshot(timed) }
                    try snapshot("‹ " + timed)
                    try snapshot(timed + " ›")
                }
            }
        }
        XCTAssertFalse(entries.isEmpty)
        try InkReadout.write(entries, at:dest.appendingPathComponent("index.json"))
    }

    @MainActor func testTimelineInk() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", let root = env["DOGSC_UI_OUT"] else {
            throw XCTSkip("Isolated CI fixture only")
        }
        let dest = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("ink", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let app = NSApplication.shared
        let saved = app.appearance
        defer { app.appearance = saved }
        let items = try InkSample.fixtures()
        var rows = [InkRecord]()
        for language in [AppLanguagePreference.simplifiedChinese, AppLanguagePreference.english] {
            AppLocalization.shared.apply(language)
            let lang = language == .english ? "en" : "zh-Hans"
            for dark in [false, true] {
                let theme = dark ? "dark" : "light"
                app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for scale in [1, 2] {
                    let fixture = try InkFixture(scale: scale, dark: dark)
                    defer {
                        fixture.panel.orderOut(nil)
                        fixture.panel.close()
                    }
                    try await fixture.open()
                    let group = lang + "-" + theme + "-" + String(scale) + "x"
                    for item in items {
                        let live = lang == "zh-Hans" && !dark && scale == 1 &&
                            ["inspect-three", "preview", "preview-many", "join", "captions"].contains(item.name)
                        let record = try await fixture.sample(item, group: group, destination: dest, measureLive: live)
                        rows.append(record)
                    }
                    try await fixture.transitions(items, key: group, destination: dest)
                }
            }
        }
        XCTAssertEqual(rows.count, items.count * 8)
        try InkReadout.write(rows, at: dest.appendingPathComponent("labels.json"))
        try Self.labels(rows, at:dest)
    }
}

