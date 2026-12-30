// External XCTest. No status item is installed. No windows, device input or
// personal project records are accessed in the runner.
import AppKit
import CryptoKit
import XCTest
@testable import DogSCApp

final class StatusViews: XCTestCase {
    @MainActor
    func testOriginalStatusTemplate() throws {
        guard let output = ProcessInfo.processInfo.environment["DOGSC_UI_OUT"], output.hasPrefix("/") else {
            throw XCTSkip("DOGSC_UI_OUT required")
        }
        let folder = URL(fileURLWithPath: output, isDirectory: true)
            .appendingPathComponent("status", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let original = DogMark.menuBarImage(description: AppIdentity.displayName)
        XCTAssertTrue(original.isTemplate)
        XCTAssertEqual(original.size, NSSize(width: 17, height: 17))
        original.cacheMode = .never
        var rows: [[String: Any]] = []
        for scale in 1...4 {
            let w = 17 * scale
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: w,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = original.size
            let canvas = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = canvas
            original.draw(in: NSRect(origin: .zero, size: original.size), from: .zero,
                          operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            let name = "status-\(scale)x.png"
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            rows.append(["file": name, "scale": scale, "points": 17, "sha256": digest])
        }
        let json = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: folder.appendingPathComponent("status.json"), options: .withoutOverwriting)
    }
}
