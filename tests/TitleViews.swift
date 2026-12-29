// Test-target-only fixture. Renders the four immutable title previews.
// No production Swift source, theme drawing code or installed font is copied.
import AppKit
import SwiftUI
import RecorderCore
import XCTest
@testable import DogSCApp

final class TitleViews: XCTestCase {
    @MainActor
    func testTitlePreviews() throws {
        let app = NSApplication.shared
        let appearance = app.appearance
        let languages = AppLocalization.shared
        let initial = AppLanguagePreference(preferredLanguages: [languages.locale.identifier])
        defer {
            app.appearance = appearance
            languages.apply(initial)
        }
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"])
        let folder = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("title-previews", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let faces = Array(TitleCard.Face.allCases)
        XCTAssertEqual(faces.count, 4)
        var index = [[String: Any]]()
        let languageOptions: [AppLanguagePreference] = [.simplifiedChinese, .english]
        for language in languageOptions {
            languages.apply(language)
            let tag = language == .english ? "en" : "zh"
            for dark in [false, true] {
                let theme = dark ? "dark" : "light"
                app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for scale in [1, 2] {
                    for width in [74, 84, 94, 104, 114, 124, 132, 142, 143, 153, 168, 192, 220] {
                        // Native LazyVGrid: two same-size columns, 7 pt gaps, 54 pt rows.
                        let size = CGSize(width: width * 2 + 7, height: 115)
                        let view = EditorTitleShelf(add: { _ in })
                            .frame(width: size.width, height: size.height)
                            .environment(\.displayScale, CGFloat(scale))
                            .environment(\.colorScheme, dark ? .dark : .light)
                            .environment(\.locale, languages.locale)
                        let renderer = ImageRenderer(content: view)
                        renderer.scale = CGFloat(scale)
                        renderer.isOpaque = false
                        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
                        let sheet = try XCTUnwrap(renderer.cgImage)
                        XCTAssertEqual(sheet.width, (width * 2 + 7) * scale)
                        XCTAssertEqual(sheet.height, 115 * scale)
                        for (n, face) in faces.enumerated() {
                            let rect = CGRect(x: n % 2 * (width + 7) * scale, y: n / 2 * 61 * scale,
                                              width: width * scale, height: 54 * scale)
                            let native = try XCTUnwrap(sheet.cropping(to: rect))
                            let bitmap = NSBitmapImageRep(cgImage: native)
                            let ink = try XCTUnwrap(bitmap.colorAt(x: native.width/2, y: native.height/2))
                            XCTAssertGreaterThan(ink.alphaComponent, 0.5)
                            let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                            let file = "\(tag)-\(theme)-\(face.rawValue)-\(width)-\(scale)x.png"
                            try bytes.write(to: folder.appendingPathComponent(file), options: .withoutOverwriting)
                            index.append(["file": file, "face": face.rawValue, "width": width, "scale": scale,
                                          "text": face.sample.text, "locale": languages.locale.identifier,
                                          "language": tag, "appearance": theme])
                        }
                    }
                }
            }
        }
        try JSONSerialization.data(withJSONObject: index, options: [.sortedKeys, .prettyPrinted])
            .write(to: folder.appendingPathComponent("index.json"), options: .withoutOverwriting)
    }
}
