// Offscreen tests consume only the immutable art returned by the app renderer.
import AppKit
import Foundation
import XCTest
import RecorderCore
@testable import DogSCApp

final class CursorViews: XCTestCase {
    @MainActor
    func testPointerEvaluation() throws {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: .aqua)
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"])
        let base = URL(fileURLWithPath:path, isDirectory:true)
        var details = [[String:Any]]()
        for (index,asset) in CursorAssetLibrary.renderAssets.enumerated() {
            guard asset.image != nil, !asset.isHidden else { continue }
            let m = asset.metrics
            let files = try [36, 88, 220, 544, 1088].map { height -> String in
                let width = max(1,Int((Double(height) * m.intrinsicSize.width / m.intrinsicSize.height).rounded()))
                let image = try XCTUnwrap(asset.rasterizedPixelImage(width:width,height:height))
                let rep = NSBitmapImageRep(cgImage:image)
                let file = "shape-\(index)-\(height).png"
                let raw = try XCTUnwrap(rep.representation(using:.png,properties:[:]))
                try raw.write(to:base.appendingPathComponent(file), options:.withoutOverwriting)
                return file
            }
            details.append(["id":asset.id.rawValue, "name":asset.displayName, "art":files,
                            "rgb":m.clickColor.rgb24,"reference":m.scaleReferenceHeight,
                            "size":[m.intrinsicSize.width,m.intrinsicSize.height],
                            "hotspot":[m.hotspot.x,m.hotspot.y]])
        }
        XCTAssertGreaterThanOrEqual(details.count, 11)
        let data = try JSONSerialization.data(withJSONObject:details,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:base.appendingPathComponent("shapes.json"))

        // Sample a synthetic pointing trajectory in all motion modes at 120Hz.
        var events = [PointerEventRecord]()
        for i in 0...72 {
            let u = Double(i) / 72
            let point = NormalizedPoint(x:0.12 + 0.6 * u, y:0.5 + 0.2 * sin(6 * u))
            events.append(PointerEventRecord(time:Double(i)/60,location:point,
                kind:[8,34,36,70].contains(i) ? .leftClick : .move))
        }
        let track = PointerTrack(events)
        var records = [[String:Any]]()
        for k in CursorMotionStyle.allCases {
            var motion = MotionStyle()
            motion.cursor = k
            for i in 0...200 {
                let t = Double(i) / 120
                let frame = try XCTUnwrap(track.evaluation(at:t,motion:motion).cursor)
                let v:[Double] = [frame.location.x,frame.location.y,frame.pressScale,frame.rotationRadians,
                                  frame.clickPhase?.progress ?? -1,frame.velocity.x,frame.velocity.y]
                records.append(["mode":k.rawValue,"time":t,"values":v])
            }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted,.sortedKeys]
        try enc.encode(events).write(to:base.appendingPathComponent("points.json"))
        let samples = try JSONSerialization.data(withJSONObject:records,options:[.prettyPrinted,.sortedKeys])
        try samples.write(to:base.appendingPathComponent("states.json"))
    }
}
