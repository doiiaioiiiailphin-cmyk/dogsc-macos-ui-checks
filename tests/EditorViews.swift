// Independent, app-only SwiftUI render tests. Single controls, no system windows.
import AppKit
import SwiftUI
import RecorderCore
import XCTest
@testable import DogSCApp

final class EditorViews: XCTestCase {
    @MainActor
    private func png<V: View>(_ view: V, size: CGSize, scale: CGFloat, dark: Bool, file: URL) throws {
        let root = view.frame(width: size.width, height: size.height)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, scale)
        let renderer = ImageRenderer(content: root)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: size.width,height: size.height)
        renderer.isOpaque = false
        let cg = try XCTUnwrap(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: cg)
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try bytes.write(to: file, options: .withoutOverwriting)
        XCTAssertGreaterThan(cg.width, 0)
    }

    @MainActor
    private func field(_ color: NSColor) -> NSImage {
        let size = NSSize(width: 160, height: 100)
        let image = NSImage(size: size)
        image.lockFocus()
        color.setFill()
        NSBezierPath(rect: NSRect(origin:.zero, size:size)).fill()
        image.unlockFocus()
        return image
    }

    @MainActor
    func testOriginalInspectorControls() throws {
        let app = NSApplication.shared
        let old = app.appearance
        defer { app.appearance = old }
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"])
        let folder = URL(fileURLWithPath: base, isDirectory:true).appendingPathComponent("controls", isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let sourceColors:[(String,NSImage?)] = [("empty",nil),("black",field(.black)),("white",field(.white))]
        let sides:[CGFloat] = [85,90,110]
        var cursorRows = [[String:Any]]()
        for dark in [false,true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let theme = dark ? "dark" : "light"
            for scale in [CGFloat(1),CGFloat(2)] {
                func dest(_ name:String) -> URL {
                    folder.appendingPathComponent("\(name)-\(theme)-\(Int(scale))x.png")
                }
                for (id,preset) in BackgroundPatternPreset.allCases.enumerated() {
                    for edge in sides {
                        try png(PatternMiniatureView(preset:preset),size:CGSize(width:edge,height:edge),
                                scale:scale,dark:dark,file:dest("grid-\(id)-\(Int(edge))"))
                    }
                }
                for (id,preset) in DynamicBackgroundPreset.allCases.enumerated() {
                    for edge in sides {
                        try png(DynamicFlowMiniatureView(preset:preset),size:CGSize(width:edge,height:edge),
                                scale:scale,dark:dark,file:dest("dynamic-\(id)-\(Int(edge))"))
                    }
                }
                let styles:[ScreenFrameStyle] = [.none,.windowLight,.windowDark,.browserLight,.browserDark,.devicePhone,.deviceTablet]
                for style in styles {
                    for selected in [false,true] {
                        for (label,field) in sourceColors {
                            for width:CGFloat in [86,91,92,110,144] {
                                let size = CGSize(width:width,height:(width/1.45).rounded())
                                let mock = EditorMockupCard(style:style,screenImage:field,isSelected:selected)
                                let name = "frame-\(style.rawValue)-\(label)-\(selected ? 1 : 0)-\(Int(width))"
                                try png(mock,size:size,scale:scale,dark:dark,file:dest(name))
                            }
                        }
                    }
                }
                for style in CursorClickEffectStyle.allCases {
                    let view = CursorClickEffectPreviewGlyph(style:style,isActive:false,color:Color(red:237/255.0,green:166/255.0,blue:71/255.0))
                    try png(view,size:CGSize(width:30,height:30),scale:scale,dark:dark,file:dest("click-\(style.rawValue)"))
                }
            }
        }
        let assets = CursorAssetLibrary.availableAssets + [CursorAssetLibrary.resolvedAsset(for:.roundedArrowWhite)].compactMap { $0 }
        for (index,asset) in assets.enumerated() {
            let image = try XCTUnwrap(asset.image)
            let shape = CursorArtwork(asset:asset,extent:29)
            cursorRows.append(["id":asset.id.rawValue,"name":asset.displayName,"index":index,
                               "size":[shape.size.width,shape.size.height],"offset":[shape.offset.width,shape.offset.height],
                               "tip":[shape.tip.x,shape.tip.y]])
            for extent:CGFloat in [29,36,64,128] {
                let art = CursorArtwork(asset:asset,extent:extent)
                let size = CGSize(width:extent+12,height:extent+12)
                let body = Image(nsImage:image).resizable().interpolation(.high)
                    .frame(width:art.size.width,height:art.size.height).offset(art.offset)
                for scale in [CGFloat(1),CGFloat(2)] {
                    try png(body,size:size,scale:scale,dark:false,
                            file:folder.appendingPathComponent("cursor-\(index)-\(Int(extent))-\(Int(scale))x.png"))
                }
            }
        }
        try JSONSerialization.data(withJSONObject:cursorRows,options:[.prettyPrinted,.sortedKeys])
            .write(to:folder.appendingPathComponent("cursor.json"))
    }
}
