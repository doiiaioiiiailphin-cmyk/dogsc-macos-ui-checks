// Standalone Apple Silicon test observer. Capture only the right edge of the
// signed application's synthetic editor window. No desktop or audio capture.
import AppKit
import CoreMedia
import CoreVideo
import ScreenCaptureKit

private final class Sink: NSObject, SCStreamOutput, SCStreamDelegate {
    let folder: URL
    let queue = DispatchQueue(label: "inspect.frames")
    var samples: [(time: Double, pixels: Data)] = []
    var width = 0
    var height = 0
    init(_ folder: URL) { self.folder = folder }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid, samples.count < 700,
              let image = CMSampleBufferGetImageBuffer(buffer),
              CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA else { return }
        let attrs = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        if let code = attrs?.first?[.status] as? NSNumber,
           SCFrameStatus(rawValue: code.intValue) != .complete { return }
        let stride = CVPixelBufferGetBytesPerRow(image)
        let w = CVPixelBufferGetWidth(image)
        let h = CVPixelBufferGetHeight(image)
        guard w >= 900, h >= 480, CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        width = 384
        height = min(h, 840)
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            for y in 0..<height {
                dst.baseAddress!.advanced(by: y*width*4).copyMemory(
                    from: base.advanced(by: y*stride + (w-width)*4), byteCount: width*4)
            }
        }
        if samples.last?.pixels == pixels { return }
        samples.append((buffer.presentationTimeStamp.seconds, pixels))
        if samples.count == 1 {
            try? Data("started".utf8).write(to: folder.appendingPathComponent("ready"))
        }
    }
    func save() throws {
        guard !samples.isEmpty else { throw NSError(domain: "NoWindowFrames", code: 1) }
        let url = folder.appendingPathComponent("inspector.bgra")
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        for frame in samples { try file.write(contentsOf: frame.pixels) }
        try file.close()
        let index: [String: Any] = ["width": width, "height": height, "seconds": samples.map { $0.time }]
        try JSONSerialization.data(withJSONObject: index).write(to: folder.appendingPathComponent("frames.json"))
        print("Inspector frames", samples.count)
    }
}

@main struct InspectorStream {
    @MainActor static func main() async throws {
        // Connect to WindowServer on the main thread before SCK starts.
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        _ = NSScreen.screens.map { ($0.frame, $0.backingScaleFactor) }
        _ = CGDisplayBounds(CGMainDisplayID())
        guard CGPreflightScreenCaptureAccess(), CommandLine.arguments.count == 2 else { exit(77) }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: {
            $0.owningApplication?.bundleIdentifier == "cn.laogou.dogsc" && $0.windowLayer == 0
            && $0.frame.width > 900 && $0.frame.height > 480
        }) else { exit(69) }
        print("Editor", window.frame, "Reduce Motion", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let sink = Sink(folder)
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width)
        config.height = Int(window.frame.height)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 6
        config.showsCursor = false
        config.capturesAudio = false
        config.includeChildWindows = false
        config.ignoreShadowsSingleWindow = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.colorSpaceName = CGColorSpace.sRGB as CFString
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window),
                              configuration: config, delegate: sink)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
        try await stream.startCapture()
        for _ in 0..<800 {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("done").path) { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await stream.stopCapture()
        try sink.queue.sync { try sink.save() }
    }
}
