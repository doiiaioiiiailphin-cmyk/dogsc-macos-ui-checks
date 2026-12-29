// Offscreen test harness, built only by glyphs.sh. No vector geometry lives here.
// The original AppLineIcon.swift is compiled verbatim in this same temporary
// translation unit so the extension can call the private Drawing.path method.
import Foundation
import AppKit
import SwiftUI

struct GlyphError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

// Core Graphics supplies the final control points for real SwiftUI paths,
// including arcs, uneven rounded rectangles, path booleans and reflections.
struct Command: Encodable {
    let op: String
    let points: [CGFloat]

    init(_ op: String, _ points: CGPoint...) {
        self.op = op
        self.points = points.flatMap { [$0.x, $0.y] }
    }

    func encode(to encoder: Encoder) throws {
        var entry = encoder.unkeyedContainer()
        try entry.encode(op)
        for value in points { try entry.encode(value) }
    }

    static func read(_ path: CGPath) -> [Command] {
        var result: [Command] = []
        path.applyWithBlock { pointer in
            let item = pointer.pointee, p = item.points
            switch item.type {
            case .moveToPoint:       result.append(Command("M", p[0]))
            case .addLineToPoint:    result.append(Command("L", p[0]))
            case .addQuadCurveToPoint: result.append(Command("Q", p[0], p[1]))
            case .addCurveToPoint:   result.append(Command("C", p[0], p[1], p[2]))
            case .closeSubpath:      result.append(Command("Z"))
            @unknown default: preconditionFailure("Unsupported CGPath element")
            }
        }
        return result
    }
}

struct Pen: Encodable {
    let width: CGFloat
    let cap, join: Int
    let miterLimit: CGFloat
    let dash: [CGFloat]
    let dashPhase: CGFloat

    init(_ pen: StrokeStyle) {
        width = pen.lineWidth
        cap = Int(pen.lineCap.rawValue)
        join = Int(pen.lineJoin.rawValue)
        miterLimit = pen.miterLimit
        dash = pen.dash
        dashPhase = pen.dashPhase
    }
}

struct AuditLayer: Encodable {
    let role, operation: String
    let opacity: Double
    let transform: [CGFloat]
    let stroke: Pen?
    let commands: [Command]
    let sourceIsEmpty: Bool
    let beforeTransformIsEmpty: Bool?
    let bridgeForEmptySource: [Command]?

    init(_ role: String, _ path: Path, _ operation: String,
         opacity: Double = 1, transform: CGAffineTransform = .identity,
         stroke: StrokeStyle? = nil, beforeTransformIsEmpty: Bool? = nil) {
        self.init(role, path.cgPath, operation, opacity: opacity, transform: transform,
                  stroke: stroke, swiftEmpty: path.isEmpty, beforeTransformIsEmpty: beforeTransformIsEmpty)
    }

    init(_ role: String, _ path: CGPath, _ operation: String,
         opacity: Double = 1, transform t: CGAffineTransform = .identity,
         stroke: StrokeStyle? = nil, swiftEmpty: Bool? = nil, beforeTransformIsEmpty: Bool? = nil) {
        self.role = role
        self.operation = operation
        self.opacity = opacity
        transform = [t.a, t.b, t.c, t.d, t.tx, t.ty]
        self.stroke = stroke.map(Pen.init)
        let raw = Command.read(path)
        sourceIsEmpty = swiftEmpty ?? path.isEmpty
        self.beforeTransformIsEmpty = beforeTransformIsEmpty
        // A bridged empty Path can expose CGRect.null coordinates. Preserve
        // that stream explicitly for diagnosis, never as drawable coordinates.
        let underlyingEmpty = beforeTransformIsEmpty ?? sourceIsEmpty
        commands = underlyingEmpty ? [] : raw
        bridgeForEmptySource = underlyingEmpty && !raw.isEmpty ? raw : nil
    }
}

// The two Canvas closures create local SwiftUI.Path values without exposing
// them. Execute their exact source with this observer as the destination.
// The separate reference images use the original SwiftUI views and Canvas.
struct AuditContext {
    var opacity: Double = 1
    var transform = CGAffineTransform.identity
    var layers: [AuditLayer] = []
    var roles: [String]

    static func observe(_ size: CGSize, roles: [String],
                        _ closure: (inout Self, CGSize) -> Void) -> [AuditLayer] {
        var observer = Self(roles: roles)
        closure(&observer, size)
        return observer.layers
    }

    mutating func scaleBy(x: CGFloat, y: CGFloat) {
        transform = transform.scaledBy(x: x, y: y)
    }

    mutating func translateBy(x: CGFloat, y: CGFloat) {
        transform = transform.translatedBy(x: x, y: y)
    }

    mutating func rotate(by angle: Angle) {
        transform = transform.rotated(by: CGFloat(angle.radians))
    }

    var nextRole: String {
        layers.count < roles.count ? roles[layers.count] : "path\(layers.count)"
    }

    mutating func fill(_ path: Path, with _: GraphicsContext.Shading) {
        let item = AuditLayer(nextRole, path, "fill", opacity: opacity, transform: transform)
        layers.append(item)
    }

    mutating func stroke(_ path: Path, with _: GraphicsContext.Shading, style: StrokeStyle) {
        let item = AuditLayer(nextRole, path, "stroke", opacity: opacity,
                         transform: transform, stroke: style)
        layers.append(item)
    }
}

extension AppLineIcon {
    func auditedLayers() -> [AuditLayer] {
        let rect = CGRect(origin: .zero, size: CGSize(width: size, height: size))
        let outline = Drawing(kind: kind, layer: .outline).path(in: rect)
        if isSolid { return [AuditLayer("outline", outline, "fill")] }
        func detail(_ layer: Layer, _ role: String, _ alpha: Double) -> AuditLayer {
            var original = Path()
            Drawing.addDetail(kind: kind, layer: layer, to: &original)
            let final = Drawing(kind: kind, layer: layer).path(in: rect)
            return AuditLayer(role, final, "fill", opacity: alpha,
                              beforeTransformIsEmpty: original.isEmpty)
        }
        return [
            detail(.face, "face", faceOpacity),
            detail(.accent, "accent", 1),
            AuditLayer("outline", outline, "stroke",
                  stroke: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        ]
    }
}

struct Glyph: Encodable {
    let name, family: String
    let width, height: Int
    let layers: [AuditLayer]
}

struct Reference: Encodable {
    let name, symbol, file: String
    let scale, width, height: Int
}

struct Results: Encodable {
    var glyphs: [Glyph] = []
    var aliases: [String: String] = [:]
    var references: [Reference] = []
}

@main @MainActor
struct GlyphAudit {
    let directory: URL
    let includeImages: Bool
    var results = Results()

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3, ["--images", "--paths-only"].contains(args[2]) else {
            throw GlyphError("Expected output directory and image mode")
        }
        var audit = Self(directory: URL(fileURLWithPath: args[1], isDirectory: true),
                         includeImages: args[2] == "--images")
        if audit.includeImages {
            _ = NSApplication.shared
            for factor in [1, 2] {
                try FileManager.default.createDirectory(
                    at: audit.directory.appendingPathComponent("\(factor)x"),
                    withIntermediateDirectories: true)
            }
        }
        try audit.run()
        let encoder = JSONEncoder()
        // Validation rejects non-numeric geometry. Only the optional raw
        // bridge diagnostics can contain these exact IEEE representations.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "+Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(audit.results)
            .write(to: audit.directory.appendingPathComponent("paths.json"), options: .atomic)
        print("DogSC \(audit.results.glyphs.count) geometry records, \(audit.results.aliases.count) aliases, \(audit.results.references.count) native references")
    }

    mutating func snapshots<V: View>(_ view: V, name: String, symbol: String,
                                     width: Int, height: Int) throws {
        guard includeImages else { return }
        for factor in [1, 2] {
            let file = "\(factor)x/\(name).png"
            let reference = try autoreleasepool { () throws -> Reference in
                let renderer = ImageRenderer(content: view)
                renderer.scale = CGFloat(factor)
                guard let image = renderer.cgImage, image.width == width * factor,
                      image.height == height * factor else {
                    throw GlyphError("Invalid native size or unavailable renderer for \(file)")
                }
                let bitmap = NSBitmapImageRep(cgImage: image)
                var visible = false
                scan: for y in 0..<image.height {
                    for x in 0..<image.width {
                        if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 {
                            visible = true
                            break scan
                        }
                    }
                }
                guard visible, let encoded = bitmap.representation(using: .png, properties: [:]) else {
                    throw GlyphError("No native pixels for \(file)")
                }
                try encoded.write(to: directory.appendingPathComponent(file), options: .atomic)
                return Reference(name: name, symbol: symbol, file: file, scale: factor,
                                 width: image.width, height: image.height)
            }
            results.references.append(reference)
        }
    }

    mutating func add<V: View>(_ view: V, _ name: String, _ family: String, _ width: Int,
                                _ height: Int, _ layers: [AuditLayer]) throws {
        guard layers.contains(where: { !$0.commands.isEmpty }) else {
            throw GlyphError("Empty \(name)")
        }
        results.glyphs.append(Glyph(name: name, family: family, width: width,
                                    height: height, layers: layers))
        try snapshots(view.foregroundStyle(.black).environment(\.colorScheme, .light),
                      name: name, symbol: name, width: width, height: height)
    }

    mutating func run() throws {
        for kind in CatalogInput.icons {
            let icon = AppLineIcon(kind: kind, size: 20)
            try add(icon, String(describing: kind), "AppLineIcon", 20, 20, icon.auditedLayers())
        }
        for alias in CatalogInput.aliases {
            guard let kind = EditorSymbolCatalog.kind(for: alias) else {
                throw GlyphError("Unresolved application alias \(alias)")
            }
            results.aliases[alias] = String(describing: kind)
        }
        for kind in TimelineGlyph.Kind.allCases {
            let name = "timeline.\(kind)"
            guard let path = TimelineGlyph.paths[kind] else { throw GlyphError("Missing \(name)") }
            let pen = StrokeStyle(lineWidth: TimelineGlyph.stroke(for: 24), lineCap: .round, lineJoin: .round)
            try add(TimelineGlyph(kind: kind, size: 24), name, "TimelineGlyph", 24, 24,
                    [AuditLayer("outline", path, "stroke", stroke: pen)])
        }
        for mark in CatalogInput.marks {
            for muted in [false, true] {
                let icon = RecorderGlyph(mark, 20, muted: muted)
                let name = "recorder.\(mark)" + (muted ? ".muted" : "")
                try add(icon, name, "RecorderGlyph", 20, mark == .arrows ? 40 : 20,
                        icon.observePaths())
            }
        }
        let square = CGSize(width: 20, height: 20)
        for n in [0, 25, 50, 75, 100] {
            let icon = SkyDaylight(phase: Double(n) / 100)
            try add(icon.frame(width: square.width, height: square.height), "daylight.\(n)",
                    "SkyDaylight", 20, 20, icon.observePaths(size: square))
        }

        // These are the original artwork's source paths, not a reconstruction
        // of the paint/clip stack. The rendered DogMark samples use that stack.
        var art = [
            AuditLayer("outer", DogArtwork.outer(), "source"),
            AuditLayer("profile", DogArtwork.profile(), "source"),
            AuditLayer("silhouette", DogArtwork.silhouette(), "source"),
            AuditLayer("ear", DogArtwork.ear(), "source"),
            AuditLayer("farEar", DogArtwork.farEar(), "source"),
            AuditLayer("nose", DogArtwork.nose(), "source"),
            AuditLayer("collar", DogArtwork.collar(), "source")
        ]
        for (role, radius) in CatalogInput.irises {
            art.append(AuditLayer(role, DogArtwork.iris(radius: radius), "source"))
        }
        results.glyphs.append(Glyph(name: "dogArtwork", family: "DogArtwork",
                                    width: 1000, height: 1000, layers: art))
        if includeImages {
            for side in [17, 24, 25, 26, 40, 41, 66, 320] {
                for (scheme, label) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                    let view = DogMark(size: CGFloat(side)).environment(\.colorScheme, scheme)
                    try snapshots(view, name: "dogMark.\(side).\(label)", symbol: "dogArtwork",
                                  width: side, height: side)
                }
            }
        }
    }
}
