// Native, offscreen test host only. The verifier supplies the upstream
// declarations and the exact FirstLight setup spans in this Swift file.
import AppKit
import CoreGraphics
import Foundation
import QuartzCore
#if !FILM_OPENGL
import Metal
#endif

private struct FilmError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@MainActor
private final class FilmTarget {
    let width: Int
    let height: Int
    let renderer: CARenderer
    let label: String
    #if FILM_OPENGL
    let context: UnsafeMutableRawPointer
    #else
    let queue: MTLCommandQueue
    let texture: MTLTexture
    #endif

    init(width: Int, height: Int) throws {
        self.width = width
        self.height = height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw FilmError("No sRGB space") }
        #if FILM_OPENGL
        guard let raw = filmCreateGL(Int32(width), Int32(height)) else { throw FilmError("No CGL framebuffer") }
        context = raw
        renderer = CARenderer(cglContext: raw, options: [kCARendererColorSpace: space])
        label = "CARenderer-CGL"
        #else
        guard let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue() else {
            throw FilmError("No Metal device or command queue")
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        guard let target = device.makeTexture(descriptor: descriptor) else { throw FilmError("No shared BGRA texture") }
        texture = target
        queue = commands
        let options: [AnyHashable: Any] = [kCARendererColorSpace: space, kCARendererMetalCommandQueue: commands]
        renderer = CARenderer(mtlTexture: target, options: options)
        label = "CARenderer-Metal"
        #endif
    }

    func close() {
        renderer.layer = nil
        CATransaction.flush()
        #if FILM_OPENGL
        filmReleaseGL(context)
        #endif
    }

    func sample(_ absoluteTime: CFTimeInterval) throws -> Data {
        #if FILM_OPENGL
        filmClearGL(context)
        #else
        // A transparent attachment must not retain the previous frame.
        guard let clear = queue.makeCommandBuffer() else { throw FilmError("Cannot clear the attachment") }
        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.texture = texture
        color.loadAction = .clear
        color.storeAction = .store
        color.clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = clear.makeRenderCommandEncoder(descriptor: pass) else {
            throw FilmError("Cannot clear the Metal texture")
        }
        encoder.endEncoding()
        clear.commit()
        #endif
        renderer.beginFrame(atTime: absoluteTime, timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let row = width * 4
        var result = Data(count: height * row)
        #if FILM_OPENGL
        let code = result.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            filmReadGL(Int32(width), Int32(height), raw.baseAddress!)
        }
        guard code == 0 else { throw FilmError("OpenGL readback failed \(code)") }
        #else
        guard let barrier = queue.makeCommandBuffer() else { throw FilmError("Cannot wait for rendering") }
        barrier.commit()
        barrier.waitUntilCompleted()
        guard barrier.status == .completed && clear.status == .completed else {
            throw FilmError("GPU command buffer failure")
        }
        result.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            texture.getBytes(raw.baseAddress!, bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        #endif
        return result
    }
}

@main
@MainActor
private enum SampleNativeFilm {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Film: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 2, ["light", "dark"].contains(args[1]) else {
            throw FilmError("Usage: Film TMP_DIR light|dark")
        }
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.prohibited)
        _ = NSScreen.screens
        let dark = args[1] == "dark"
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let folder = URL(fileURLWithPath: args[0], isDirectory: true)
        let path = folder.appendingPathComponent("pixels.bgra")
        try Data().write(to: path, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: path)
        defer { try? file.close() }
        let width = Int(FilmFixture.screen.frame.width)
        let height = Int(FilmFixture.screen.frame.height)
        let target = try FilmTarget(width: width, height: height)
        defer { target.close() }
        let (root, tree, seconds, goal, side) = FilmFixture.originalTree(theme: dark ? .night : .day)
        let clock = root.convertTime(tree.beginTime, to: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        target.renderer.bounds = root.bounds
        target.renderer.layer = root
        CATransaction.commit()
        CATransaction.flush()

        let fps = 60
        let count = Int(ceil(seconds * Double(fps)))
        var records = [[String: Any]]()
        // Prime the render target at the original zero time. No new drawing.
        _ = try target.sample(clock)
        for i in 0..<count {
            try autoreleasepool {
                let at = clock + Double(i) / Double(fps)
                let pixels = try target.sample(at)
                try file.write(contentsOf: pixels)
                records.append(["index": i, "pts": i, "timescale": fps, "rendererTime": at,
                                "width": width, "height": height])
            }
        }
        try file.synchronize()
        let destination = FilmFixture.window.frame
        let result: [String: Any] = [
            "version": 1, "origin": "source-slice-offscreen", "renderer": target.label,
            "theme": args[1], "format": "BGRA8-premultiplied-sRGB", "targetFPS": fps, "frameCount": count,
            "treeBeginTime": tree.beginTime, "treeBeginHostTime": clock, "seconds": seconds,
            "screen": [0, 0, width, height], "scale": FilmFixture.screen.backingScaleFactor,
            "welcome": [destination.minX, root.bounds.maxY - destination.maxY, destination.width, destination.height],
            "goal": [goal.x, goal.y], "landingSide": side, "frames": records
        ]
        let document = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
        try document.write(to: folder.appendingPathComponent("index.json"), options: .withoutOverwriting)
        print("\(target.label) supplied \(count) frames of \(width) x \(height)")
    }
}
