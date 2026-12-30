// External XCTest only. capture/appearance.py supplies unchanged stock
// declarations and shape expressions in the runner's disposable package.
import AppKit
import CryptoKit
import SwiftUI
import XCTest
@testable import DogSCApp

// @APPEARANCE_CHOICES@

private struct OriginalRing: View {
    var body: some View {
        // @SELECTION_STROKE@
    }
}

private struct OriginalWash: View {
    struct State { let isPressed: Bool }
    let hovered: Bool
    let configuration: State
    var body: some View {
        let isEnabled = true
        let style = EditorToolbarPressButtonStyle()
        let showsHover = style.showsHover
        let cornerRadius = style.cornerRadius
        let cornerStyle = style.cornerStyle
        // @HOVER_CONDITION@
        // @TOOLBAR_OVERLAY@
    }
}

final class SettingsViews: XCTestCase {
    @MainActor
    func testOriginalAppearance() async throws {
        guard let root = ProcessInfo.processInfo.environment["DOGSC_UI_OUT"], root.hasPrefix("/") else {
            throw XCTSkip("DOGSC_UI_OUT required")
        }
        let folder = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("appearance")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let application = NSApplication.shared
        let oldAppearance = application.appearance
        let oldLanguage = AppLanguageSettings.shared.selection
        defer {
            application.appearance = oldAppearance
            _ = AppLocalization.shared.apply(oldLanguage)
        }
        _ = AppLocalization.shared.apply(.simplifiedChinese)
        var rows: [[String: Any]] = []
        for dark in [false, true] {
            let scheme = dark ? "dark" : "light"
            application.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for scale in [CGFloat(1), CGFloat(2)] {
                func save(_ id: String, _ image: CGImage, height: Int) throws {
                    XCTAssertEqual(image.width, Int(scale) * 82)
                    XCTAssertEqual(image.height, Int(scale) * height)
                    let file = "\(id)-\(scheme)-\(Int(scale))x.png"
                    let bitmap = NSBitmapImageRep(cgImage: image)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: folder.appendingPathComponent(file), options: .withoutOverwriting)
                    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    rows.append(["file": file, "name": id, "scheme": scheme,
                                 "scale": Int(scale), "size": [82,height], "sha256": digest])
                }
                let ring = OriginalRing().frame(width: 74, height: 44).padding(4)
                try save("ring", render(ring, height: 52, dark: dark, scale: scale), height: 52)
                for (name, hovered, pressed) in [("idle",false,false), ("hover",true,false),
                                                 ("press",true,true)] {
                    let wash = OriginalWash(hovered: hovered, configuration: .init(isPressed: pressed))
                    try save("wash-" + name, render(wash, height: 73, dark: dark, scale: scale), height: 73)
                }

                // No input events, global monitor, screen recording or app window.
                // Render the actual unmodified picker into our own clear host.
                let options = AppAppearancePreference.allCases
                XCTAssertEqual(options.count, 3)
                for (index, selected) in options.enumerated() {
                    let surface = AppearanceChoices(preference: .constant(selected))
                        .frame(width: 262, height: 73, alignment: .topLeading)
                        .environment(\.colorScheme, dark ? .dark : .light)
                        .environment(\.displayScale, scale)
                    let host = NSHostingController(rootView: surface)
                    let panel = NSPanel(contentRect: NSRect(x: 248, y: 368, width: 262, height: 73),
                                        styleMask: [.borderless], backing: .buffered, defer: false)
                    panel.isReleasedWhenClosed = false
                    panel.ignoresMouseEvents = true
                    panel.isOpaque = false
                    panel.hasShadow = false
                    panel.backgroundColor = .clear
                    panel.contentViewController = host
                    panel.setContentSize(NSSize(width: 262, height: 73))
                    panel.orderFrontRegardless()
                    defer { panel.orderOut(nil); panel.close() }
                    try await Task.sleep(for: .milliseconds(320))
                    host.view.layoutSubtreeIfNeeded()
                    panel.displayIfNeeded()
                    let box = host.view.bounds
                    XCTAssertEqual(box.size, NSSize(width: 262, height: 73))
                    let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                        pixelsWide: 262 * Int(scale), pixelsHigh: 73 * Int(scale),
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                    rep.size = box.size
                    host.view.cacheDisplay(in: box, to: rep)
                    let frame = try XCTUnwrap(rep.cgImage)
                    // Only the illustration itself, including its 4pt selector
                    // inset. Never emit a complete button, label or window.
                    for i in [index, (index + 1) % options.count] {
                        let crop = CGRect(x: CGFloat(i * 90) * scale, y: 0, width: 82 * scale, height: 52 * scale)
                        let image = try XCTUnwrap(frame.cropping(to: crop))
                        let id = "choice-" + options[i].rawValue + (index == i ? "-on" : "-off")
                        try save(id, image, height: 52)
                    }
                }
            }
        }
        XCTAssertEqual(rows.count, 40)
        let manifest = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        try manifest.write(to: folder.appendingPathComponent("manifest.json"), options: .withoutOverwriting)
    }

    @MainActor
    private func render<V: View>(_ view: V, height: CGFloat, dark: Bool, scale: CGFloat) throws -> CGImage {
        let body = view.frame(width: 82, height: height)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, scale)
        let renderer = ImageRenderer(content: body)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: 82, height: height)
        renderer.isOpaque = false
        return try XCTUnwrap(renderer.cgImage)
    }
}
