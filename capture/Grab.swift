// A separate macOS command-line process. No app injection, desktop capture,
// screen recording permission requests, Accessibility access or input events.
// Build with xcrun swiftc -parse-as-library -swift-version 5 -O Grab.swift -o grab
import AppKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

private struct Failure: Error, CustomStringConvertible {
    let status: String
    let code: Int32
    let description: String

    init(_ status: String, _ code: Int32, _ message: String) {
        self.status = status
        self.code = code
        self.description = message
    }

    static let usage = Failure("invalid_arguments", 64,
        "Usage: grab PID OUTPUT_DIR PREFIX [waitMs [count [intervalMs]]] | grab --check [PID]")
    static let permission = Failure("permission_required", 77,
        "Screen Recording access is not available to this process. No permission was requested.")
    static let missing = Failure("target_unavailable", 69,
        "The specified DogSC application is not running or its process identity changed.")
}

private struct Options {
    let pid: pid_t
    let directory: URL
    let prefix: String
    let waitMs: UInt64
    let count: Int
    let intervalMs: UInt64

    static func targetPID(_ raw: String) throws -> pid_t {
        guard let pid = pid_t(raw), pid > 1 else { throw Failure.usage }
        return pid
    }

    init(_ args: [String]) throws {
        guard (3...6).contains(args.count) else { throw Failure.usage }
        pid = try Self.targetPID(args[0])
        guard !args[1].isEmpty, !args[2].isEmpty, args[2] != ".", args[2] != "..",
              !args[2].contains("/"), !args[2].contains("\\"),
              !args[2].contains(":"), args[2].rangeOfCharacter(from: .controlCharacters) == nil,
              let wait = UInt64(args.count > 3 ? args[3] : "0"),
              let frames = Int(args.count > 4 ? args[4] : "1"), frames > 0,
              let interval = UInt64(args.count > 5 ? args[5] : "100"),
              wait <= UInt64.max / 1_000_000, interval <= UInt64.max / 1_000_000 else {
            throw Failure.usage
        }
        directory = URL(fileURLWithPath: args[1], isDirectory: true).standardizedFileURL
        prefix = args[2]
        waitMs = wait
        count = frames
        intervalMs = interval
    }

    var manifest: URL { directory.appendingPathComponent(prefix + ".json") }
}

@MainActor
private struct Target {
    let pid: pid_t
    let bundle: String
    let app: NSRunningApplication

    init(_ pid: pid_t) throws {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            throw Failure.missing
        }
        guard let bundle = app.bundleIdentifier,
              ["cn.laogou.dogsc", "cn.laogou.dogsc.dev"].contains(bundle),
              app.executableURL?.lastPathComponent == "DogSC" else {
            throw Failure("wrong_target", 65,
                "Refusing to capture a process other than the DogSC release or development app.")
        }
        self.pid = pid
        self.bundle = bundle
        self.app = app
    }

    func check() throws {
        guard !app.isTerminated,
              let current = NSRunningApplication(processIdentifier: pid),
              current.isEqual(app), current.bundleIdentifier == bundle,
              current.executableURL == app.executableURL else {
            throw Failure.missing
        }
    }

    @available(macOS 14.2, *)
    func owns(_ window: SCWindow) -> Bool {
        guard let owner = window.owningApplication else { return false }
        return owner.processID == pid && owner.bundleIdentifier == bundle
    }
}

private struct Window: Encodable {
    let id: UInt32
    let pid: pid_t
    let title: String
    let titleAvailable: Bool
    let layer: Int
    let onScreen: Bool
    let order: Int
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    var scale: Double = 1
    var contentX: Double = 0
    var contentY: Double = 0
    var contentWidth: Double = 0
    var contentHeight: Double = 0
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
    var startedMs: Double = 0
    var completedMs: Double = 0
    var file: String?
    var error: String?

    @available(macOS 14.2, *)
    init(_ source: SCWindow, pid: pid_t, order: Int) {
        let rect = source.frame
        id = source.windowID
        self.pid = pid
        title = source.title ?? ""
        titleAvailable = source.title != nil
        layer = Int(source.windowLayer)
        onScreen = source.isOnScreen
        self.order = order
        x = Double(rect.origin.x)
        y = Double(rect.origin.y)
        width = Double(rect.width)
        height = Double(rect.height)
    }
}

private struct Frame: Encodable {
    let index: Int
    let startedMs: Double
    var completedMs: Double = 0
    var windows: [Window] = []
    var error: String?
}

private struct Manifest: Encodable {
    let version = 1
    let pid: pid_t
    let prefix: String
    let waitMs: UInt64
    let count: Int
    let intervalMs: UInt64
    let startedUTC = ISO8601DateFormatter().string(from: Date())
    let coordinateSystem = "global points; origin at main display top left; +x right; +y down"
    let timebase = "milliseconds since launch, monotonic"
    var bundleIdentifier: String?
    var status = "starting"
    var screenRecordingAllowed = false
    var imageCount = 0
    var failureCount = 0
    var frames: [Frame] = []
    var error: String?
    var exitCode: Int32?

    init(_ options: Options) {
        pid = options.pid
        prefix = options.prefix
        waitMs = options.waitMs
        count = options.count
        intervalMs = options.intervalMs
    }

    func write(_ target: URL, create: Bool = false) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        try data.write(to: target, options: create ? .withoutOverwriting : .atomic)
    }
}

private let epoch = DispatchTime.now().uptimeNanoseconds

private func elapsed() -> Double {
    let origin = epoch
    return Double(DispatchTime.now().uptimeNanoseconds - origin) / 1_000_000
}

private func detail(_ error: Error) -> String {
    if let f = error as? Failure { return f.description }
    let e = error as NSError
    return "\(e.domain) (\(e.code)) \(e.localizedDescription)"
}

private func savePNG(_ image: CGImage, to target: URL) throws {
    guard let bytes = CFDataCreateMutable(nil, 0),
          let writer = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
        throw Failure("output_error", 74, "Could not initialize a PNG writer.")
    }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else {
        throw Failure("output_error", 74, "Could not encode PNG.")
    }
    try (bytes as Data).write(to: target, options: .withoutOverwriting)
}

@MainActor
private func requireAccess(_ target: Target) throws {
    try target.check()
    guard CGPreflightScreenCaptureAccess() else { throw Failure.permission }
}

@available(macOS 14.2, *)
@MainActor
private func capture(_ window: SCWindow, target: Target, index: Int, order: Int,
                     options: Options) async throws -> Window {
    try requireAccess(target)
    guard target.owns(window) else { throw Failure.missing }

    var result = Window(window, pid: target.pid, order: order)
    result.startedMs = elapsed()
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let bounds = filter.contentRect
    result.scale = max(1, Double(filter.pointPixelScale))
    result.contentX = Double(bounds.origin.x)
    result.contentY = Double(bounds.origin.y)
    result.contentWidth = bounds.width > 0 ? Double(bounds.width) : result.width
    result.contentHeight = bounds.height > 0 ? Double(bounds.height) : result.height

    let config = SCStreamConfiguration()
    config.width = max(1, Int((result.contentWidth * result.scale).rounded()))
    config.height = max(1, Int((result.contentHeight * result.scale).rounded()))
    config.captureResolution = .best
    config.showsCursor = false
    config.capturesAudio = false
    config.includeChildWindows = false
    config.ignoreShadowsSingleWindow = true
    config.shouldBeOpaque = false

    do {
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try requireAccess(target)
        guard target.owns(window) else { throw Failure.missing }
        result.pixelWidth = image.width
        result.pixelHeight = image.height
        let name = "\(options.prefix)-\(String(format: "%04d", index))-w\(window.windowID).png"
        try savePNG(image, to: options.directory.appendingPathComponent(name))
        result.file = name
    } catch let failure as Failure {
        throw failure
    } catch {
        try requireAccess(target)
        result.error = detail(error)
    }
    result.completedMs = elapsed()
    return result
}

@available(macOS 14.2, *)
@MainActor
private func collect(options: Options, target: Target, report: inout Manifest) async throws {
    try requireAccess(target)
    if options.waitMs > 0 {
        try await Task.sleep(nanoseconds: options.waitMs * 1_000_000)
    }
    report.status = "capturing"
    for index in 0..<options.count {
        let start = DispatchTime.now().uptimeNanoseconds
        var frame = Frame(index: index, startedMs: elapsed())
        do {
            try requireAccess(target)
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            try requireAccess(target)
            // Do not discard untitled windows, nonzero layers or small menus.
            // Start with floating windows before the comparatively costly editor.
            let own = content.windows.filter { target.owns($0) && $0.isOnScreen && !$0.frame.isEmpty }
            let ordered = own.enumerated().sorted {
                if $0.element.windowLayer != $1.element.windowLayer {
                    return $0.element.windowLayer > $1.element.windowLayer
                }
                return $0.offset < $1.offset
            }
            for (order, window) in ordered {
                let result = try await capture(window, target: target, index: index, order: order, options: options)
                frame.windows.append(result)
                if result.file != nil { report.imageCount += 1 }
                else { report.failureCount += 1 }
            }
        } catch {
            frame.error = detail(error)
            frame.completedMs = elapsed()
            report.frames.append(frame)
            report.failureCount += 1
            if let failure = error as? Failure { throw failure }
            try requireAccess(target)
            if index + 1 == options.count && report.imageCount == 0 {
                throw Failure("capture_error", 70, detail(error))
            }
            continue
        }
        frame.completedMs = elapsed()
        report.frames.append(frame)
        if index + 1 < options.count {
            try report.write(options.manifest)
            let spent = DispatchTime.now().uptimeNanoseconds - start
            let requested = options.intervalMs * 1_000_000
            if spent < requested {
                try await Task.sleep(nanoseconds: requested - spent)
            }
        }
    }
    if report.imageCount == 0 {
        if report.failureCount > 0 {
            throw Failure("capture_error", 70, "No selected window was captured. See per-window errors.")
        }
        throw Failure("no_windows", 69, "No visible window belonging to the specified DogSC process.")
    }
}

private func emit(_ status: String, allowed: Bool, code: Int32, message: String? = nil,
                  file: String? = nil, images: Int = 0) -> Int32 {
    var output: [String: Any] = ["status": status, "screenRecordingAllowed": allowed,
                                  "exitCode": Int(code), "imageCount": images]
    if let message { output["error"] = message }
    if let file { output["manifest"] = file }
    if let data = try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys]) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
    return code
}

@main
private enum Grab {
    @MainActor static func main() async {
        // Establish the WindowServer connection on the main thread before
        // ScreenCaptureKit starts its background work. Never become active.
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        _ = NSScreen.screens.map { ($0.frame, $0.backingScaleFactor) }
        _ = CGDisplayBounds(CGMainDisplayID())
        _ = elapsed()
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            if args.first == "--check" {
                guard args.count <= 2 else { throw Failure.usage }
                if args.count == 2 {
                    let target = try Target(Options.targetPID(args[1]))
                    try target.check()
                }
                guard CGPreflightScreenCaptureAccess() else { throw Failure.permission }
                exit(emit("available", allowed: true, code: 0))
            }
            let options = try Options(args)
            try FileManager.default.createDirectory(at: options.directory, withIntermediateDirectories: true)
            var report = Manifest(options)
            // Reserve a unique series name before enumerating any windows.
            try report.write(options.manifest, create: true)
            do {
                let target = try Target(options.pid)
                report.bundleIdentifier = target.bundle
                report.screenRecordingAllowed = CGPreflightScreenCaptureAccess()
                guard #available(macOS 14.2, *) else {
                    throw Failure("unsupported_os", 69, "This collector requires macOS 14.2 or later.")
                }
                try await collect(options: options, target: target, report: &report)
                report.status = report.failureCount == 0 ? "available" : "partial"
                report.exitCode = report.failureCount == 0 ? 0 : 1
            } catch {
                let failure = error as? Failure
                report.status = failure?.status ?? "output_error"
                report.exitCode = failure?.code ?? 74
                report.error = detail(error)
                if report.status == "permission_required" { report.screenRecordingAllowed = false }
            }
            try report.write(options.manifest)
            exit(emit(report.status, allowed: report.screenRecordingAllowed, code: report.exitCode ?? 70,
                      message: report.error, file: options.manifest.lastPathComponent, images: report.imageCount))
        } catch {
            let failure = error as? Failure
            exit(emit(failure?.status ?? "output_error", allowed: CGPreflightScreenCaptureAccess(),
                      code: failure?.code ?? 74, message: detail(error)))
        }
    }
}

