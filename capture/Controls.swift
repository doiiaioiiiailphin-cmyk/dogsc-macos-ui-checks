// Built by controls.sh with unmodified source spans from DogSC v0.4.3.
// The only graphics here come from original views or their original Path methods.
@main @MainActor
struct ControlAudit {
    let directory: URL
    let includeImages = true
    var results = Results()
    var native: [String: Data] = [:]

    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        _ = NSApplication.shared
        var session = Self(directory: out)
        for factor in [1, 2] {
            try FileManager.default.createDirectory(at: out.appendingPathComponent("\(factor)x"),
                                                     withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if CommandLine.arguments.dropFirst(2).first == "--take-disabled" {
            for (scheme, label) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                let key = Self.cameraTake(recording: false, ready: false).environment(\.colorScheme, scheme)
                try session.snapshots(key, name: "take.disabled.\(label)", symbol: "RecorderTakeKey",
                                      width: 38, height: 38)
            }
            try encoder.encode(session.results).write(to: out.appendingPathComponent("controls.json"))
            return
        }
        try session.readPaths()
        try session.artwork()
        try encoder.encode(session.results).write(to: out.appendingPathComponent("controls.json"))
        try session.templates()
        try encoder.encode(session.native).write(to: out.appendingPathComponent("native.json"))
        print("Captured \(session.results.glyphs.count) original path records, \(session.results.references.count) references and \(session.native.count) native templates.")
    }

    mutating func readPaths() throws {
        let square = CGSize(width: 20, height: 20)
        for (shape, name) in [(WindowMark.close, "close"), (.minimize, "minimize"), (.zoom, "zoom")] {
            let path = shape.path(in: CGRect(origin: .zero, size: square))
            let layer = AuditLayer("outline", path, "stroke", stroke: Self.windowStroke())
            results.glyphs.append(Glyph(name: "windowMark." + name, family: "WindowMark",
                                        width: 20, height: 20, layers: [layer]))
        }
        for ready in [true, false] {
            let side = ready ? 38 : 36
            let shape = RecorderTakePlate(ready: ready)
            let path = shape.path(in: CGRect(x: 0, y: 0, width: side, height: side))
            results.glyphs.append(Glyph(name: ready ? "take.ready" : "take.stop", family: "RecorderTakePlate",
                                        width: side, height: side, layers: [AuditLayer("face", path, "fill")]))
        }
        for n in 0...100 {
            let a = CGFloat(n) / 100
            let sky = SkyDaylight(phase: Double(a))
            results.glyphs.append(Glyph(name: "daylight.\(n)", family: "SkyDaylight",
                                        width: 20, height: 20, layers: sky.observePaths(size: square)))
            for page in EditorLibraryPanel.Page.allCases where page != .ai {
                let shape = EditorShelfSymbol(shelf: page, amount: a)
                let path = shape.path(in: CGRect(x: 0, y: 0, width: 22, height: 22))
                let name = "shelf.\(page).\(n)"
                // Endpoint widths are from EditorLibraryRail's stroke modifier.
                // Intermediate paths retain both endpoint widths in the manifest.
                let layer = (n == 0 || n == 100) ?
                    AuditLayer("outline", path, "stroke", stroke: Self.railStroke(active: n == 100)) :
                    AuditLayer("outline", path, "source")
                results.glyphs.append(Glyph(name: name, family: "EditorShelfSymbol",
                                            width: 22, height: 22, layers: [layer]))
                if n == 0 || n == 100 {
                    let view = shape.stroke(style: Self.railStroke(active: n == 100))
                        .frame(width: 22, height: 22).foregroundStyle(.black)
                    try snapshots(view, name: name, symbol: name, width: 22, height: 22)
                }
            }
        }
    }

    mutating func artwork() throws {
        for (scheme, label) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            for side in [18, 21, 38, 43, 46, 68] {
                let view = DogMark(size: CGFloat(side)).environment(\.colorScheme, scheme)
                try snapshots(view, name: "dogMark.\(side).\(label)", symbol: "dogArtwork", width: side, height: side)
            }
            let welcome = DogPortrait().frame(width: 416, height: 416).environment(\.colorScheme, scheme)
            try snapshots(welcome, name: "dogPortrait.\(label)", symbol: "dogPortrait", width: 416, height: 416)
            for hot in [false, true] {
                let view = Self.portrait(colorScheme: scheme, hot: hot, tilt: .zero)
                    .frame(width: 416, height: 416).environment(\.colorScheme, scheme)
                try snapshots(view, name: "dogShadow.\(hot).\(label)", symbol: "dogShadow", width: 416, height: 416)
                for (stopping, preview, state) in [(false, false, "ready"), (true, false, "stop"), (false, true, "preview")] {
                    let side = stopping ? 36 : 38
                    let key = Self.take(stopping: stopping, preview: preview, hovered: hot).environment(\.colorScheme, scheme)
                    try snapshots(key, name: "take.\(state).\(hot).\(label)", symbol: "RecorderTakeKey",
                                  width: side, height: side)
                }
            }
            for selected in [false, true] {
                let view = Self.radio(selected: selected).environment(\.colorScheme, scheme)
                try snapshots(view, name: "radio.\(selected).\(label)", symbol: "RecorderChoiceRow", width: 15, height: 15)
            }
        }
        for factor in [1, 2] {
            let input = IntroAsset(scale: CGFloat(factor), theme: .day)
            guard let cg = input.makePortrait(side: 320), let png = NSBitmapImageRep(cgImage: cg)
                .representation(using: .png, properties: [:]) else { throw GlyphError("Missing introduction artwork") }
            let file = "\(factor)x/dogIntro.png"
            try png.write(to: directory.appendingPathComponent(file))
            results.references.append(Reference(name: "dogIntro", symbol: "DogArtwork", file: file,
                                                scale: factor, width: cg.width, height: cg.height))
        }
    }

    mutating func template<V: View>(_ view: V, _ name: String, _ side: Int, tall: Bool = false) throws {
        for factor in [1, 2] {
            let key = "\(name)/\(side)/\(factor)"
            let png: Data = try autoreleasepool {
                let renderer = ImageRenderer(content: view.foregroundStyle(.black).environment(\.colorScheme, .light))
                renderer.scale = CGFloat(factor)
                guard let image = renderer.cgImage, image.width == side * factor,
                      image.height == (tall ? 2 : 1) * side * factor,
                      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw GlyphError("Native rendering failed for \(key)") }
                return data
            }
            native[key] = png
        }
    }

    mutating func templates() throws {
        for n in [10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 24, 26, 28] {
            let side = CGFloat(n)
            for kind in CatalogInput.icons {
                try template(AppLineIcon(kind: kind, size: side), String(describing: kind), n)
            }
            for kind in TimelineGlyph.Kind.allCases {
                try template(TimelineGlyph(kind: kind, size: side), "timeline.\(kind)", n)
            }
            for mark in CatalogInput.marks {
                for muted in [false, true] {
                    let name = "recorder.\(mark)" + (muted ? ".muted" : "")
                    try template(RecorderGlyph(mark, side, muted: muted), name, n, tall: mark == .arrows)
                }
            }
            for active in [false, true] {
                let amount = active ? 100 : 0
                let sky = SkyDaylight(phase: active ? 1 : 0).frame(width: side, height: side)
                try template(sky, "daylight.\(amount)", n)
                if n == 18 || n == 21 || n == 22 {
                    for page in EditorLibraryPanel.Page.allCases where page != .ai {
                        let symbol = EditorShelfSymbol(shelf: page, amount: active ? 1 : 0)
                            .stroke(style: Self.railStroke(active: active)).frame(width: side, height: side)
                        try template(symbol, "shelf.\(page).\(amount)", n)
                    }
                }
            }
        }
    }
}

