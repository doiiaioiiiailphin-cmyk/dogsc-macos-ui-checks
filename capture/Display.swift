// Standalone helper for a disposable macOS runner.
// xcrun swiftc -O Display.swift -o display
// ./display --list
// ./display --hold 900 > display.json &
// Keep this process alive until the UI tests finish. CGDisplaySetDisplayMode
// reverts automatically on process exit. No permanent configuration is written.
import CoreGraphics
import Darwin
import Foundation

private func emit(_ result: [String: Any]) {
    do {
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(data + Data([10]))
    } catch {
        FileHandle.standardOutput.write(Data("{\"status\":\"json_error\"}\n".utf8))
        exit(74)
    }
}

private func isOneToOne(_ mode: CGDisplayMode) -> Bool {
    mode.width == mode.pixelWidth && mode.height == mode.pixelHeight
}

private func describes(_ a: CGDisplayMode, _ b: CGDisplayMode) -> Bool {
    a.width == b.width && a.height == b.height
        && a.pixelWidth == b.pixelWidth && a.pixelHeight == b.pixelHeight
}

private func info(_ mode: CGDisplayMode) -> [String: Any] {
    [
        "id": Int(mode.ioDisplayModeID),
        "width": mode.width, "height": mode.height,
        "pixelWidth": mode.pixelWidth, "pixelHeight": mode.pixelHeight,
        "scaleX": Double(mode.pixelWidth) / Double(max(mode.width, 1)),
        "scaleY": Double(mode.pixelHeight) / Double(max(mode.height, 1)),
        "oneToOne": isOneToOne(mode),
        "refreshRate": mode.refreshRate.isFinite ? mode.refreshRate : 0,
        "usableForDesktop": mode.isUsableForDesktopGUI(),
        "flags": UInt64(mode.ioFlags)
    ]
}

private func rank(_ mode: CGDisplayMode) -> (Int, Int, Int, Double, Int) {
    let w = mode.width, h = mode.height
    let group: Int
    if w == 1920 && h == 1200 {
        group = 0
    } else if w >= 1920 && h >= 1200 {
        group = 1
    } else if w == 1920 && h == 1080 {
        group = 2
    } else if w >= 1920 && h >= 1080 {
        group = 3
    } else if w >= 1600 && h >= 900 {
        group = 4
    } else {
        group = 5
    }
    // Among ample modes choose the least extra area. Below 1920 wide,
    // preserve as much working area as possible. Prefer 1x, then near 60 Hz.
    let area = w * h
    let rate = mode.refreshRate.isFinite ? mode.refreshRate : 0
    return (group, group == 5 ? -area : (isOneToOne(mode) ? 0 : 1),
            group == 5 ? (isOneToOne(mode) ? 0 : 1) : (group == 4 ? -area : area),
            abs(rate - 60), Int(mode.ioDisplayModeID))
}

private func run() {
    let args = Array(CommandLine.arguments.dropFirst())
    let listOnly = args == ["--list"]
    let hold: UInt32
    if args.isEmpty || listOnly {
        hold = 0
    } else if args.count == 2 && args[0] == "--hold", let seconds = UInt32(args[1]) {
        hold = seconds
    } else {
        emit(["status": "invalid_arguments", "usage": "display [--list | --hold SECONDS]"])
        exit(64)
    }
    let display = CGMainDisplayID()
    let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
    let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode])
        ?? (CGDisplayCopyAllDisplayModes(display, nil) as? [CGDisplayMode]) ?? []
    var response: [String: Any] = [
        "displayID": Int(display), "modes": modes.map(info), "modeCount": modes.count,
        "pid": Int(getpid()), "holdSeconds": Int(hold), "temporary": true
    ]
    guard let original = CGDisplayCopyDisplayMode(display) else {
        response["status"] = "no_main_display"
        emit(response)
        exit(69)
    }
    response["initial"] = info(original)
    var actual = original
    var attempts = [[String: Any]]()
    var status = listOnly ? "listed" : "unchanged"
    if !listOnly {
        var candidates = modes.filter {
            $0.isUsableForDesktopGUI() && $0.width > 0 && $0.height > 0
        }
        if !candidates.contains(where: { describes($0, original) }) {
            candidates.append(original)
        }
        for candidate in candidates.sorted(by: { rank($0) < rank($1) }) {
            if describes(candidate, actual) { break }
            let result = CGDisplaySetDisplayMode(display, candidate, nil)
            actual = CGDisplayCopyDisplayMode(display) ?? actual
            attempts.append(["requested": info(candidate), "result": Int(result.rawValue),
                             "actual": info(actual)])
            if result == .success {
                status = describes(candidate, actual) ? "changed" : "mode_mismatch"
                break
            }
            status = "fallback"
        }
    }
    let bounds = CGDisplayBounds(display)
    response["status"] = status
    response["attempts"] = attempts
    response["selected"] = info(actual)
    response["bounds"] = ["x": Double(bounds.minX), "y": Double(bounds.minY),
                          "width": Double(bounds.width), "height": Double(bounds.height)]
    response["width"] = actual.width
    response["height"] = actual.height
    response["pixelWidth"] = actual.pixelWidth
    response["pixelHeight"] = actual.pixelHeight
    emit(response)
    if hold > 0 { _ = sleep(hold) }
}

run()

