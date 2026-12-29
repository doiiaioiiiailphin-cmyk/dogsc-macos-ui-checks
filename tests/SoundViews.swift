// Render only original isolated insert/favorite buttons and excerpt grips.
// No media is opened. All control actions are inert.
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
                for selected in [false, true] {
                    let name = selected ? "favorite-on" : "favorite"
                    let item = EditorMediaCardActions.Item(id: "favorite", symbol: selected ? .starFilled : .star,
                                                          help: "", selected: selected, action: {})
                    let row = EditorMediaCardActions(items: [item], tileWidth: nil)
                    try store(sample(row, width: 22, height: 22, scale: scale, dark: dark), name: name + "-row")
                    for size in 13...21 {
                        let width = CGFloat(64 + (size - 13) * 82 / 8 + 1)
                        let metrics = EditorMediaTileMetrics(width: width)
                        XCTAssertEqual(metrics.iconPlate, CGFloat(size))
                        let tile = EditorMediaCardActions(items: [item], tileWidth: width)
                            .frame(width: 27, height: 27, alignment: .topTrailing)
                        try store(sample(tile, width: 27, height: 27, scale: scale, dark: dark), name: "\(name)-\(size)")
                    }
                }
                let add = EditorMediaCardActions.Item(id: "place", symbol: .plus, help: "", action: {})
                let place = EditorMediaCardActions(items: [add], tileWidth: nil)
                try store(sample(place, width: 22, height: 22, scale: scale, dark: dark), name: "insert-row")
                // The movie grip lies outside the artwork. Keep a transparent
                // 7-point gutter, aligned flush against either edge of the trim.
                for height in 16...26 {
                    let narrow = height == 16
                    let grip = max(height, 17)
                    let width = narrow ? 87 : Int((Double(grip) / 0.11).rounded())
                    let tall = 72 + grip % 2
                    let geometry = MediaExcerptScale(width: CGFloat(width), duration: source.duration, video: true)
                    let handles = EditorMediaRangeHandles(source: source, scale: geometry, height: CGFloat(tall),
                                                          hovered: true, trim: .constant(nil))
                        .padding(.horizontal, 7)
                    let picture = try sample(handles, width: width + 14, height: tall, scale: scale, dark: dark)
                    for leading in [true, false] {
                        let rect = CGRect(x: leading ? 0 : (7 + width) * scale,
                                          y: ((tall - grip) / 2 - 1) * scale,
                                          width: 7 * scale, height: (grip + 2) * scale)
                        let suffix = narrow ? "small" : String(grip)
                        try store(XCTUnwrap(picture.cropping(to: rect)),
                                  name: (leading ? "video-in-" : "video-out-") + suffix)
                    }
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
