// External observer of a single visible DogSC-owned window. No audio,
// display filters, UI manipulation, permission requests or app modification.
import AppKit
import Compression
import CoreGraphics
import CoreMedia
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import ScreenCaptureKit

private typealias JSON = [String: Any]

private struct Problem: Error, CustomStringConvertible {
    let name: String
    let code: Int32
    let description: String
    init(_ name: String, _ code: Int32, _ text: String) {
        self.name = name
        self.code = code
        description = text
    }
    static let usage = Problem("invalid_arguments", 64,
        "Usage: clip PID OUTPUT_DIR PREFIX intro|replay|new|WINDOW_ID [durationMs [waitMs [fps]]]")
    static let denied = Problem("permission_required", 77, "Screen Recording access is unavailable.")
    static let target = Problem("target_unavailable", 69, "Expected a running DogSC application with the specified PID.")
}

private func describe(_ error: Error) -> String {
    if let problem = error as? Problem { return problem.description }
    let value = error as NSError
    return "\(value.domain) (\(value.code)) \(value.localizedDescription)"
}

private func rectangle(_ rect: CGRect) -> JSON {
    ["x": Double(rect.origin.x), "y": Double(rect.origin.y),
     "width": Double(rect.width), "height": Double(rect.height)]
}

private func attachmentRect(_ value: Any?) -> JSON? {
    if let box = value as? CGRect { return rectangle(box) }
    if let raw = value as? NSDictionary,
       let box = CGRect(dictionaryRepresentation: raw as CFDictionary) { return rectangle(box) }
    return nil
}

private func encoded(_ json: JSON) throws -> Data {
    try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
}

private func finish(_ summary: JSON, _ code: Int32) -> Never {
    if let data = try? encoded(summary) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
    exit(code)
}

private struct Request {
    let pid: pid_t
    let output: URL
    let prefix: String
    let selector: String
    let id: CGWindowID?
    let duration: UInt64
    let wait: UInt64
    let fps: Int32

    var manifest: URL { output.appendingPathComponent(prefix + ".json") }
    var ready: URL { output.appendingPathComponent(prefix + ".ready") }
    var payload: URL { output.appendingPathComponent(prefix + ".frames") }

    init() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard (4...7).contains(args.count), let pid = pid_t(args[0]), pid > 1,
              !args[1].isEmpty, !args[2].isEmpty, args[2] != ".", args[2] != "..",
              !args[2].contains("/"), !args[2].contains("\\"), !args[2].contains(":"),
              args[2].rangeOfCharacter(from: .controlCharacters) == nil,
              let duration = UInt64(args.count > 4 ? args[4] : "3900"),
              let wait = UInt64(args.count > 5 ? args[5] : "12000"),
              let fps = Int32(args.count > 6 ? args[6] : "60"), (1...120).contains(fps),
              duration > 0, duration <= UInt64.max / 1_000_000,
              wait <= UInt64.max / 1_000_000 else { throw Problem.usage }
        self.pid = pid
        output = URL(fileURLWithPath: args[1], isDirectory: true).standardizedFileURL
        prefix = args[2]
        selector = args[3]
        id = CGWindowID(selector)
        self.duration = duration
        self.wait = wait
        self.fps = fps
        guard ["intro", "replay", "new"].contains(selector) || (id ?? 0) > 0 else { throw Problem.usage }
    }

    func signal(_ status: String, _ window: CGWindowID? = nil) throws {
        var data: JSON = ["pid": Int(pid), "selector": selector, "status": status, "hostTicks": String(mach_absolute_time())]
        if let window { data["windowID"] = Int(window) }
        try encoded(data).write(to: ready, options: .withoutOverwriting)
    }
}

// Identity is pinned to a running application, not a bundle name search.
@MainActor
private final class Owner {
    let pid: pid_t
    let bundle: String
    let app: NSRunningApplication
    private var previous: [String]?
    private(set) var observations: [JSON] = []
    init(_ pid: pid_t) throws {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let name = app.bundleIdentifier, ["cn.laogou.dogsc", "cn.laogou.dogsc.dev"].contains(name),
              app.executableURL?.lastPathComponent == "DogSC" else { throw Problem.target }
        self.pid = pid
        self.app = app
        bundle = name
    }

    func check() throws {
        guard !app.isTerminated, let live = NSRunningApplication(processIdentifier: pid),
              live.isEqual(app), live.bundleIdentifier == bundle, live.executableURL == app.executableURL
        else { throw Problem.target }
        guard CGPreflightScreenCaptureAccess() else { throw Problem.denied }
    }

    func owns(_ w: SCWindow) -> Bool {
        w.owningApplication?.processID == pid && w.owningApplication?.bundleIdentifier == bundle
            && w.isOnScreen && !w.frame.isEmpty
    }

    func windows() async throws -> ([SCWindow], [CGRect]) {
        try check()
        let raw = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try check()
        let windows = raw.windows.filter { self.owns($0) }
        let signature = [String(app.isActive)] + windows.map { "\($0.windowID)/\($0.windowLayer)/\($0.frame)" }.sorted()
        if signature != previous {
            previous = signature
            let entries: [JSON] = windows.map { w in
                ["id": Int(w.windowID), "layer": Int(w.windowLayer), "box": rectangle(w.frame),
                 "title": w.title ?? ""]
            }
            observations.append(["hostTicks": String(mach_absolute_time()),
                                 "appActive": app.isActive, "windows": entries])
        }
        return (windows, raw.displays.map { $0.frame })
    }

    private func isStage(_ window: SCWindow, displays: [CGRect]) -> Bool {
        // FirstLaunchIntroduction creates a borderless stage one level above
        // the menu bar, exactly covering the selected display.
        guard Int(window.windowLayer) == NSWindow.Level.mainMenu.rawValue + 1 else { return false }
        let f = window.frame
        return displays.contains {
            abs($0.minX - f.minX) <= 1 && abs($0.minY - f.minY) <= 1 &&
            abs($0.width - f.width) <= 1 && abs($0.height - f.height) <= 1
        }
    }

    private func waitForWelcome(_ request: Request) async throws -> ([SCWindow], [CGRect]) {
        // On a fresh VM the automatic launch film can still be on screen six
        // seconds after open(1). Its welcome window is visible underneath for
        // the final 1.07 s. A replay click at that point would just skip it.
        let start = DispatchTime.now().uptimeNanoseconds
        var clearSince: UInt64?
        var welcomeID: CGWindowID?
        repeat {
            let sample = try await windows()
            let now = DispatchTime.now().uptimeNanoseconds
            let stageVisible = sample.0.contains { isStage($0, displays: sample.1) }
            let candidate = sample.0.first {
                $0.windowLayer == 0 && $0.frame.width >= 320 && $0.frame.height >= 180
                    && ($0.title?.localizedCaseInsensitiveContains("DogSC") ?? false)
            }
            if app.isActive && !stageVisible, let candidate {
                if welcomeID != candidate.windowID {
                    welcomeID = candidate.windowID
                    clearSince = now
                }
                if let clearSince, now - clearSince >= 250_000_000 { return sample }
            } else {
                welcomeID = nil
                clearSince = nil
            }
            if now - start >= request.wait * 1_000_000 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        } while true
        throw Problem("replay_not_ready", 69, "The active welcome window did not settle after the startup stage.")
    }

    func warmCandidate(_ request: Request) async throws -> (SCWindow, CGRect) {
        let sample = try await waitForWelcome(request)
        guard let w = sample.0.first(where: {
            $0.windowLayer == 0 && $0.frame.width >= 320 && $0.frame.height >= 180
                && ($0.title?.localizedCaseInsensitiveContains("DogSC") ?? false)
        }), let display = sample.1.first(where: { $0.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) })
        else { throw Problem("replay_not_ready", 69, "No visible DogSC welcome window on a display.") }
        return (w, display)
    }

    func find(_ request: Request) async throws -> SCWindow {
        var sample: ([SCWindow], [CGRect])
        if request.selector == "replay" {
            sample = try await waitForWelcome(request)
        } else {
            sample = try await windows()
        }
        let baseline = Set(sample.0.map { $0.windowID })
        if request.id == nil { try request.signal("watching") }
        let start = DispatchTime.now().uptimeNanoseconds
        repeat {
            for w in sample.0.sorted(by: { $0.windowLayer > $1.windowLayer }) {
                if let id = request.id {
                    if id == w.windowID { return w }
                } else if request.selector == "new" {
                    if !baseline.contains(w.windowID) { return w }
                } else if isStage(w, displays: sample.1) {
                    return w
                }
            }
            if DispatchTime.now().uptimeNanoseconds - start >= request.wait * 1_000_000 { break }
            try await Task.sleep(nanoseconds: 6_000_000)
            sample = try await windows()
        } while true
        throw Problem("no_window", 69, "No visible DogSC window matched the selector before its deadline.")
    }
}

// Raw DEFLATE (RFC 1951) over a key frame or an exact bytewise XOR with the
// preceding frame. Each sample has its own stream, length and decoded hash.
private func compressed(_ input: Data, against previous: Data?) -> (Data, String) {
    let count = input.count
    var delta = input
    if let previous {
        delta.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            previous.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                let end = count - count % 8
                for i in stride(from: 0, to: end, by: 8) {
                    let a = dst.loadUnaligned(fromByteOffset: i, as: UInt64.self)
                    let b = src.loadUnaligned(fromByteOffset: i, as: UInt64.self)
                    dst.storeBytes(of: a ^ b, toByteOffset: i, as: UInt64.self)
                }
                for i in end..<count { dst[i] ^= src[i] }
            }
        }
    }
    var output = Data(count: count)
    let n = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
        delta.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            compression_encode_buffer(dst.baseAddress!.assumingMemoryBound(to: UInt8.self), count,
                                      src.baseAddress!.assumingMemoryBound(to: UInt8.self), count,
                                      nil, COMPRESSION_ZLIB)
        }
    }
    guard n > 0, n < count else { return (input, "raw") }
    output.count = n
    return (output, previous == nil ? "deflate" : "xor-deflate")
}

private final class Archive: @unchecked Sendable {
    private let file: FileHandle
    private let queue = DispatchQueue(label: "dogsc.capture.compress", qos: .userInitiated, attributes: .concurrent)
    private let workers: DispatchSemaphore
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var records = [JSON]()
    private var offset = 0
    private var failure: String?
    private var stopNotice: String?
    private let memoryLimit = min(2 * 1024 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory / 3))
    private var held = 0
    private var frames: [(data: Data?, count: Int, metadata: JSON)] = []
    private let overflow = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".clip")
    private var spill: FileHandle?

    init(_ url: URL, bytesPerFrame: Int) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        file = try FileHandle(forWritingTo: url)
        workers = DispatchSemaphore(value: min(8, max(1, 120_000_000 / max(1, bytesPerFrame))))
    }

    var stopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failure != nil || stopNotice != nil
    }

    func stop(_ message: String, failed: Bool = false) {
        lock.lock()
        if failed { failure = failure ?? message } else { stopNotice = stopNotice ?? message }
        lock.unlock()
    }

    // No hashing or compression while the original film is running. Preserve
    // the first few seconds in RAM. Spill any excess to one temporary file.
    func submit(_ raw: Data, metadata: JSON) {
        if held + raw.count <= memoryLimit && spill == nil {
            frames.append((raw, raw.count, metadata))
            held += raw.count
            return
        }
        do {
            if spill == nil {
                try Data().write(to: overflow, options: .withoutOverwriting)
                spill = try FileHandle(forUpdating: overflow)
            }
            try spill?.write(contentsOf: raw)
            frames.append((nil, raw.count, metadata))
        } catch { stop(describe(error), failed: true) }
    }

    private func encode(_ raw: Data, previous: Data?, metadata: JSON) {
        workers.wait()
        group.enter()
        queue.async { [self] in
            defer { workers.signal(); group.leave() }
            autoreleasepool {
                let (bytes, method) = compressed(raw, against: previous)
                var info = metadata
                info["encoding"] = method
                info["sha256"] = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
                info["length"] = bytes.count
                // Completion can be out of order. Offsets are explicit, and the
                // final frame index is sorted by callback ordinal, never by I/O.
                lock.lock()
                defer { lock.unlock() }
                guard failure == nil else { return }
                do {
                    try file.write(contentsOf: bytes)
                    info["offset"] = offset
                    offset += bytes.count
                    records.append(info)
                } catch {
                    failure = describe(error)
                }
            }
        }
    }

    func complete() throws -> JSON {
        defer {
            try? spill?.close()
            if spill != nil { try? FileManager.default.removeItem(at: overflow) }
        }
        var previous: Data?
        var width = 0
        try spill?.seek(toOffset: 0)
        for index in frames.indices {
            let info = frames[index].metadata
            let nextWidth = info["width"] as? Int ?? 0
            var bytes = frames[index].data
            if bytes == nil { bytes = try spill?.read(upToCount: frames[index].count) }
            guard let raw = bytes, raw.count == frames[index].count else {
                stop("Incomplete temporary frame.", failed: true)
                break
            }
            frames[index].data = nil
            let delta = width == nextWidth && previous?.count == raw.count && index % 120 != 0
            encode(raw, previous: delta ? previous : nil, metadata: info)
            previous = raw
            width = nextWidth
        }
        group.wait()
        try file.close()
        lock.lock()
        defer { lock.unlock() }
        var report: JSON = ["bytes": offset, "frameCount": records.count, "bufferedBytes": held,
                            "spilledBytes": frames.reduce(0, { $0 + $1.count }) - held,
                            "frames": records.sorted {
            ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0)
        }]
        if let failure { report["writerError"] = failure }
        if let stopNotice { report["stopNotice"] = stopNotice }
        return report
    }
}

private final class Sink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let samples = DispatchQueue(label: "dogsc.capture.samples", qos: .userInteractive)
    // State below is confined to the sample delivery queue.
    private var destination: Archive?
    private var expectedScreen: CGRect?
    private var discarded = 0
    private var ordinal = 0
    private var active = true
    private var events = [JSON]()

    var warmFrames: Int { samples.sync { discarded } }

    func attach(_ archive: Archive, stage: CGRect?) {
        samples.sync {
            destination = archive
            expectedScreen = stage
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let reason = describe(error)
        samples.async { [weak self] in self?.destination?.stop(reason) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, active, buffer.isValid else { return }
        guard let archive = destination else {
            // No image buffer, metadata, hash or pixel from the warm-up
            // welcome window is copied or retained.
            discarded += 1
            return
        }
        guard !archive.stopped else { return }
        let arrived = mach_absolute_time()
        let all = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        let attrs = all?.first ?? [:]
        let rawStatus = (attrs[.status] as? NSNumber)?.intValue ?? -1
        let status = SCFrameStatus(rawValue: rawStatus)
        let pts = buffer.presentationTimeStamp
        var info: JSON = ["pts": pts.value, "timescale": pts.timescale, "status": rawStatus,
                          "arrivalTicks": String(arrived)]
        if let display = attrs[.displayTime] as? NSNumber { info["displayTicks"] = display.stringValue }
        if let value = attrs[.scaleFactor] as? NSNumber { info["scaleFactor"] = value }
        if let value = attrs[.contentScale] as? NSNumber { info["contentScale"] = value }
        if let rect = attachmentRect(attrs[.contentRect]) { info["contentRect"] = rect }
        if #available(macOS 15.2, *), let rect = attachmentRect(attrs[.screenRect]) { info["screenRect"] = rect }
        if let f = expectedScreen {
            // updateContentFilter may deliver a queued sample for the previous
            // window. Only the new, display-sized stage is ever archived.
            guard let box = info["screenRect"] as? JSON,
                  let x = box["x"] as? Double, let y = box["y"] as? Double,
                  let w = box["width"] as? Double, let h = box["height"] as? Double,
                  abs(x - Double(f.minX)) <= 1, abs(y - Double(f.minY)) <= 1,
                  abs(w - Double(f.width)) <= 1, abs(h - Double(f.height)) <= 1
            else { return }
        }
        guard status == .complete || status == .started else {
            events.append(info)
            if ordinal > 0 && (status == .suspended || status == .blank) { archive.stop("Window suspended or blank.") }
            return
        }
        guard pts.isNumeric, let pixels = buffer.imageBuffer else {
            events.append(info)
            return
        }
        guard CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else {
            archive.stop("Could not lock a BGRA frame.", failed: true)
            return
        }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        let row = width * 4
        guard width > 0, height > 0, stride >= row, let source = CVPixelBufferGetBaseAddress(pixels) else {
            CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
            archive.stop("Missing BGRA pixel data.", failed: true)
            return
        }
        let raw: Data
        if row == stride {
            raw = Data(bytes: source, count: height * row)
        } else {
            var packed = Data(count: height * row)
            packed.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) in
                for y in 0..<height {
                    memcpy(dest.baseAddress!.advanced(by: y * row), source.advanced(by: y * stride), row)
                }
            }
            raw = packed
        }
        CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        info["index"] = ordinal
        info["width"] = width
        info["height"] = height
        archive.submit(raw, metadata: info)
        ordinal += 1
    }

    func close() -> [JSON] {
        samples.sync {
            active = false
            destination = nil
            return events
        }
    }
}

@MainActor
private final class WindowStream {
    let sink: Sink
    let stream: SCStream
    let width: Int
    let height: Int
    var active = false

    init(_ filter: SCContentFilter, width: Int, height: Int, fps: Int32) throws {
        self.width = width
        self.height = height
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.captureResolution = .best
        config.queueDepth = 6
        config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        config.colorSpaceName = CGColorSpace.sRGB as CFString
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = false
        config.showsCursor = false
        config.includeChildWindows = false
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        // SCStream.h specifies clear as the default. Its backgroundColor property
        // is assign, so storing a temporary CGColor here leaves a dangling pointer.
        let output = Sink()
        sink = output
        stream = SCStream(filter: filter, configuration: config, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.samples)
    }

    func start() async throws {
        try await stream.startCapture()
        active = true
    }

    func stop() async throws {
        guard active else { return }
        active = false
        try await stream.stopCapture()
    }
}

@MainActor
private func record(_ options: Request, into manifest: inout JSON) async throws {
    let owner = try Owner(options.pid)
    defer { manifest["observations"] = owner.observations }
    manifest["reduceMotion"] = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    manifest["stageLayer"] = NSWindow.Level.mainMenu.rawValue + 1
    manifest["appActiveAtStart"] = owner.app.isActive
    try owner.check()
    manifest["bundleIdentifier"] = owner.bundle
    manifest["watchTicks"] = String(mach_absolute_time())
    var session: WindowStream?
    var writer: Archive?
    var failure: Error?
    do {
        if options.selector == "replay", #available(macOS 15.2, *) {
            let (welcome, display) = try await owner.warmCandidate(options)
            guard owner.owns(welcome) else { throw Problem.target }
            let filter = SCContentFilter(desktopIndependentWindow: welcome)
            let scale = max(1, Double(filter.pointPixelScale))
            let width = max(1, Int((Double(display.width) * scale).rounded()))
            let height = max(1, Int((Double(display.height) * scale).rounded()))
            manifest["warmWindowID"] = Int(welcome.windowID)
            manifest["warmRequestedTicks"] = String(mach_absolute_time())
            do {
                let warm = try WindowStream(filter, width: width, height: height, fps: options.fps)
                try await warm.start()
                session = warm
                for _ in 0..<100 {
                    if warm.sink.warmFrames > 0 { break }
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
                manifest["warmStartedTicks"] = String(mach_absolute_time())
            } catch {
                manifest["warmError"] = describe(error)
                try? await session?.stop()
                session = nil
            }
            writer = try Archive(options.payload, bytesPerFrame: width * height * 4)
        }
        manifest["status"] = "watching"
        manifest["observations"] = owner.observations
        try encoded(manifest).write(to: options.manifest, options: .atomic)
        let w = try await owner.find(options)
        manifest["detectedTicks"] = String(mach_absolute_time())
        manifest["window"] = rectangle(w.frame).merging([
            "id": Int(w.windowID), "pid": Int(owner.pid), "title": w.title ?? "",
            "layer": Int(w.windowLayer)
        ]) { a, _ in a }
        guard owner.owns(w) else { throw Problem.target }
        let filter = SCContentFilter(desktopIndependentWindow: w)
        let scale = max(1, Double(filter.pointPixelScale))
        let source = filter.contentRect
        let width = max(1, Int((Double(source.width > 0 ? source.width : w.frame.width) * scale).rounded()))
        let height = max(1, Int((Double(source.height > 0 ? source.height : w.frame.height) * scale).rounded()))
        manifest["scale"] = scale
        manifest["contentRect"] = rectangle(source)
        manifest["payload"] = options.payload.lastPathComponent
        if writer == nil { writer = try Archive(options.payload, bytesPerFrame: width * height * 4) }
        guard let archive = writer else { throw Problem("writer_error", 74, "Cannot initialize archive.") }
        if let warm = session, warm.width != width || warm.height != height {
            try? await warm.stop()
            session = nil
        }
        manifest["startRequestedTicks"] = String(mach_absolute_time())
        if let warm = session {
            manifest["warmDiscarded"] = warm.sink.warmFrames
            warm.sink.attach(archive, stage: w.frame)
            try await warm.stream.updateContentFilter(filter)
            manifest["switchedFilter"] = true
        } else {
            let cold = try WindowStream(filter, width: width, height: height, fps: options.fps)
            session = cold
            cold.sink.attach(archive, stage: nil)
            manifest["status"] = "starting_stream"
            manifest["observations"] = owner.observations
            try encoded(manifest).write(to: options.manifest, options: .atomic)
            try await cold.start()
        }
        manifest["startedTicks"] = String(mach_absolute_time())
        manifest["status"] = "capturing"
        try encoded(manifest).write(to: options.manifest, options: .atomic)
        if options.id != nil { try options.signal("capturing", w.windowID) }
        let start = DispatchTime.now().uptimeNanoseconds
        while !archive.stopped {
            let spent = DispatchTime.now().uptimeNanoseconds - start
            let duration = options.duration * 1_000_000
            if spent >= duration { break }
            try await Task.sleep(nanoseconds: min(120_000_000, duration - spent))
            if archive.stopped { break }
            let visible = try await owner.windows().0
            if !visible.contains(where: { $0.windowID == w.windowID }) {
                manifest["windowHiddenTicks"] = String(mach_absolute_time())
                break
            }
        }
    } catch {
        failure = error
    }
    do { try await session?.stop() }
    catch { manifest["stopError"] = describe(error) }
    manifest["stoppedTicks"] = String(mach_absolute_time())
    if let session { manifest["events"] = session.sink.close() }
    if let writer {
        manifest["status"] = "compressing"
        manifest["observations"] = owner.observations
        try encoded(manifest).write(to: options.manifest, options: .atomic)
        manifest.merge(try writer.complete()) { _, value in value }
        manifest["completedTicks"] = String(mach_absolute_time())
    }
    if let failure { throw failure }
    if let message = manifest["writerError"] as? String {
        throw Problem("writer_error", 74, message)
    }
    if (manifest["frameCount"] as? Int ?? 0) == 0 {
        throw Problem("no_frames", 70, manifest["stopNotice"] as? String ?? "No complete video frame was delivered.")
    }
}

@main
private enum Clip {
    @MainActor static func main() async {
        // Initialize AppKit and WindowServer before any SCK worker. An
        // accessory that takes focus would end the original intro instantly.
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        _ = NSScreen.screens.map { ($0.frame, $0.backingScaleFactor) }
        _ = CGDisplayBounds(CGMainDisplayID())
        do {
            let request = try Request()
            let fm = FileManager.default
            try fm.createDirectory(at: request.output, withIntermediateDirectories: true)
            guard !fm.fileExists(atPath: request.payload.path), !fm.fileExists(atPath: request.ready.path) else {
                throw Problem("output_error", 74, "An output with the same prefix already exists.")
            }
            var clock = mach_timebase_info_data_t()
            mach_timebase_info(&clock)
            var manifest: JSON = [
                "version": 1, "status": "starting", "pid": Int(request.pid),
                "selector": request.selector, "targetFPS": Int(request.fps),
                "durationMs": request.duration, "waitMs": request.wait,
                "startedUTC": ISO8601DateFormatter().string(from: Date()),
                "clockNumer": Int(clock.numer), "clockDenom": Int(clock.denom),
                "format": "BGRA8-premultiplied-sRGB", "screenRecordingAllowed": CGPreflightScreenCaptureAccess()
            ]
            try encoded(manifest).write(to: request.manifest, options: .withoutOverwriting)
            var code: Int32 = 0
            do {
                try await record(request, into: &manifest)
                manifest["status"] = "available"
            } catch {
                let issue = error as? Problem
                let allowed = CGPreflightScreenCaptureAccess()
                manifest["screenRecordingAllowed"] = allowed
                manifest["status"] = issue?.name ?? (allowed ? "capture_error" : "permission_required")
                manifest["error"] = describe(error)
                code = issue?.code ?? (allowed ? 70 : 77)
            }
            manifest["exitCode"] = Int(code)
            try encoded(manifest).write(to: request.manifest, options: .atomic)
            var summary = manifest.filter { ["status","screenRecordingAllowed","exitCode","error","bytes","frameCount",
                                             "stopNotice","writerError"].contains($0.key) }
            summary["manifest"] = request.manifest.lastPathComponent
            finish(summary, code)
        } catch {
            let issue = error as? Problem
            let code = issue?.code ?? 74
            finish(["status": issue?.name ?? "output_error", "exitCode": Int(code), "error": describe(error)], code)
        }
    }
}

