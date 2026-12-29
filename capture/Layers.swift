// The compiled prefix contains the same verified FirstLight / SequenceArt
// source spans and CARenderer host as the full, native reference take.
private struct Region {
    var x: Int
    var y: Int
    var w: Int
    var h: Int

    var list: [Int] { [x, y, w, h] }

    func union(_ other: Region) -> Region {
        if w == 0 { return other }
        if other.w == 0 { return self }
        let x0 = min(x, other.x), y0 = min(y, other.y)
        return Region(x: x0, y: y0, w: max(x + w, other.x + other.w) - x0,
                      h: max(y + h, other.y + other.h) - y0)
    }
}

@main @MainActor
private enum NativeLayers {
    static let width = 1920
    static let height = 1080
    static let fps = 60
    static let total = 215
    static let empty = Region(x: 0, y: 0, w: 0, h: 0)

    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Layers: \(error)\n".utf8))
            exit(1)
        }
    }

    // Read the alpha channel of the real layer. No substitute marker is
    // introduced. The original eye alone supplies the two geometric probes.
    static func measure(_ raw: Data) -> (Region, [Double]) {
        raw.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            let words = bytes.bindMemory(to: UInt32.self)
            var left = width, right = 0, top = height, bottom = 0
            var mass = 0, horizontal = 0, vertical = 0, opaque = 0
            for y in 0..<height {
                let row = (height - y - 1) * width
                for x in 0..<width {
                    let a = Int(words[row + x] >> 24)
                    if a == 0 { continue }
                    left = min(left, x)
                    right = max(right, x + 1)
                    top = min(top, y)
                    bottom = max(bottom, y + 1)
                    mass += a
                    horizontal += a * x
                    vertical += a * y
                    if a >= 128 { opaque += 1 }
                }
            }
            if mass == 0 { return (empty, [0, 0, 0, 0]) }
            return (Region(x: left, y: top, w: right - left, h: bottom - top),
                    [Double(horizontal) / Double(mass) + 0.5, Double(vertical) / Double(mass) + 0.5,
                     Double(mass) / 255, Double(opaque)])
        }
    }

    static func extract(_ raw: Data, _ region: Region) -> Data {
        let count = region.w * 4
        var crop = Data(count: count * region.h)
        crop.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            raw.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                for i in 0..<region.h {
                    let row = (height - 1 - region.y - i) * width
                    memcpy(out.baseAddress!.advanced(by: i * count),
                           src.baseAddress!.advanced(by: 4 * (row + region.x)), count)
                }
            }
        }
        return crop
    }

    static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 2, ["light", "dark"].contains(args[1]) else { throw FilmError("Need folder and appearance") }
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.prohibited)
        _ = NSScreen.screens
        let dark = args[1] == "dark"
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let folder = URL(fileURLWithPath: args[0], isDirectory: true)
        var regions = Array(repeating: empty, count: total)
        var summary = [String: Any]()
        let original = FilmFixture.window
        defer { FilmFixture.window = original }
        for item in ["assembly", "wordmark", "base", "eye", "shiftedEye"] {
            let shifted = item == "shiftedEye"
            let onlyEye = item == "eye" || shifted
            // An otherwise identical, in-bounds window displaced on the same
            // display measures how the real flight reacts to its destination.
            let viewport = shifted ? original.frame.offsetBy(dx: 500, dy: -235) : original.frame
            FilmFixture.window = FilmFixture.Viewport(frame: viewport, backingScaleFactor: 1)
            let target = try FilmTarget(width: width, height: height)
            defer { target.close() }
            let (root, tree, seconds, goal, side) = FilmFixture.originalTree(theme: dark ? .night : .day)
            guard let layers = tree.sublayers, layers.count == 3, layers[2] is CATextLayer,
                  let dot = layers[1].sublayers?.last else { throw FilmError("Unexpected native stage") }
            let clock = root.convertTime(tree.beginTime, to: nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // Isolate existing layers. Their animations, masks, colours,
            // transforms and filters are unchanged.
            tree.sublayers = [layers[item == "base" ? 0 : item == "wordmark" ? 2 : 1]]
            if onlyEye { layers[1].sublayers = [dot] }
            target.renderer.bounds = root.bounds
            target.renderer.layer = root
            CATransaction.commit()
            CATransaction.flush()

            let path = folder.appendingPathComponent(item + ".bgra")
            try Data().write(to: path, options: .withoutOverwriting)
            let file = try FileHandle(forWritingTo: path)
            defer { try? file.close() }
            var index = [[String: Any]]()
            _ = try target.sample(clock)
            for i in 0..<total {
                try autoreleasepool {
                    let time = clock + Double(i) / Double(fps)
                    let raw = try target.sample(time)
                    var info: [String: Any] = ["index": i, "pts": i, "timescale": fps, "rendererTime": time]
                    let region: Region
                    if item == "base" {
                        // Only save the original background hidden by foreground.
                        // Outside the union it already exists in the full take.
                        region = regions[i]
                    } else {
                        let (visible, values) = measure(raw)
                        region = visible
                        info["alphaMoments"] = values
                        if !onlyEye { regions[i] = regions[i].union(region) }
                    }
                    info["box"] = region.list
                    if !onlyEye && region.w > 0 {
                        try file.write(contentsOf: extract(raw, region))
                    }
                    index.append(info)
                }
            }
            summary[item] = ["frames": index, "goal": [goal.x, goal.y], "landingSide": side,
                             "renderer": target.label, "seconds": seconds] as [String: Any]
            print("Finished \(item)")
        }
        let data = try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys, .withoutEscapingSlashes])
        try data.write(to: folder.appendingPathComponent("layers.json"), options: .withoutOverwriting)
    }
}
