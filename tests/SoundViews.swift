// Render only the insert control and the two crop grips. No media is opened.
import AppKit
import RecorderCore
import SwiftUI
import XCTest
@testable import DogSCApp

final class SoundViews: XCTestCase {
    @MainActor
    private func sample<V: View>(_ control: V, width: Int, height: Int, scale: Int, dark: Bool) throws -> CGImage {
        let content = control
            .frame(width: CGFloat(width), height: CGFloat(height))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, CGFloat(scale))
        let renderer = ImageRenderer(content: content)
        renderer.scale = CGFloat(scale)
        renderer.proposedSize = ProposedViewSize(width: CGFloat(width), height: CGFloat(height))
        renderer.isOpaque = false
        return try XCTUnwrap(renderer.cgImage)
    }

    @MainActor
    func testSoundControls() throws {
        let app = NSApplication.shared
        let appearance = app.appearance
        defer { app.appearance = appearance }
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"])
        let folder = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("sound-controls", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = EditorMediaExcerpt(path: "")
        source.loadDuration(10)
        for dark in [false, true] {
            let theme = dark ? "dark" : "light"
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for scale in [1, 2] {
                func store(_ image: CGImage, name: String) throws {
                    let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    let url = folder.appendingPathComponent("\(name)-\(theme)-\(scale)x.png")
                    try bytes.write(to: url, options: .withoutOverwriting)
                }
                for hovered in [false, true] {
                    let button = MediaInsertButton(hovered: hovered, action: {})
                    try store(sample(button, width: 23, height: 23, scale: scale, dark: dark),
                              name: hovered ? "insert-hover" : "insert")
                }
                for height in 17...26 {
                    // Fixed 8 pt gutter. The native handle extends 1 pt into the range.
                    let width = Int((Double(height) / 0.11).rounded())
                    let geometry = MediaExcerptScale(width: CGFloat(width), duration: source.duration)
                    let handles = EditorMediaRangeHandles(source: source, scale: geometry, height: CGFloat(height),
                                                          hovered: true, trim: .constant(nil))
                    let image = try sample(handles, width: width, height: height, scale: scale, dark: dark)
                    for leading in [true, false] {
                        let rect = CGRect(x: leading ? 0 : (width - 9) * scale, y: 0, width: 9 * scale, height: height * scale)
                        try store(XCTUnwrap(image.cropping(to: rect)), name: (leading ? "in-" : "out-") + String(height))
                    }
                }
            }
        }
    }
}
