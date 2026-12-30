// Tests target only. Sample an unmodified AssistantMeter and its paused state.
// This test creates no AgentChatModel, conversation, CLI, event, account or network request.
import AppKit
import QuartzCore
import SwiftUI
import XCTest
@testable import DogSCApp

final class AssistantMeterViews: XCTestCase {
    private struct Frame: Codable {
        let elapsed: Double
        let referenceDate: Double
        let snapshotSeconds: Double
        let index: Int
    }
    private struct Film: Codable {
        let frames: [Frame]
        let reduceMotion: Bool
        let scale: Int
        let width: Int
        let height: Int
        let nativePeriod: Double
    }

    @MainActor
    func testOriginalMeter() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", let root = env["DOGSC_UI_OUT"] else {
            throw XCTSkip("Only runs in a fresh test runner")
        }
        let app = NSApplication.shared
        let savedAppearance = app.appearance
        defer { app.appearance = savedAppearance }
        for dark in [false,true] {
            let theme = dark ? "dark" : "light"
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for scale in [1,2] {
                // Paused uses t=0 in AgentActivityViews.swift, independent of the host clock.
                let body = VStack(spacing: 0) {
                    AssistantMeter().environment(\.libraryPageActive, true)
                    AssistantMeter().environment(\.libraryPageActive, false)
                }
                .environment(\.editorIsActive, true)
                .environment(\.displayScale, CGFloat(scale))
                .environment(\.colorScheme, dark ? .dark : .light)
                .frame(width:19,height:36)
                let folder = URL(fileURLWithPath:root,isDirectory:true)
                    .appendingPathComponent("assistant-meter/\(theme)-\(scale)x",isDirectory:true)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let host = NSHostingController(rootView:body)
                let window = NSPanel(contentRect:NSRect(x:240,y:190,width:19,height:36),
                                     styleMask:[.borderless,.nonactivatingPanel],
                                     backing:.buffered,defer:false)
                window.isReleasedWhenClosed = false
                window.ignoresMouseEvents = true
                window.isOpaque = false
                window.hasShadow = false
                window.backgroundColor = .clear
                window.contentViewController = host
                window.orderFrontRegardless()
                defer { window.orderOut(nil); window.close() }
                host.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                try await Task.sleep(for:.milliseconds(330))
                let box = host.view.bounds
                guard box.width==19, box.height==36, host.view.window === window else {
                    XCTFail("Unexpected meter view size or owner")
                    return
                }
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                var captures: [(Double,Double,Double,NSBitmapImageRep)] = []
                let zero = CACurrentMediaTime()
                while CACurrentMediaTime()-zero < 2.35 && captures.count < 400 {
                    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,
                        pixelsWide:19*scale,pixelsHigh:36*scale,bitsPerSample:8,samplesPerPixel:4,
                        hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
                    bitmap.size = box.size
                    let reference = Date.timeIntervalSinceReferenceDate
                    let begin = CACurrentMediaTime()
                    host.view.cacheDisplay(in:box,to:bitmap)
                    let finish = CACurrentMediaTime()
                    captures.append(((begin+finish)/2-zero, reference, finish-begin, bitmap))
                    try await Task.sleep(for:.milliseconds(7))
                }
                // Write every timestamp, saving identical bitmaps only once.
                var indices: [Data:Int] = [:]
                var frames: [Frame] = []
                for shot in captures {
                    let png = try XCTUnwrap(shot.3.representation(using:.png,properties:[:]))
                    let index = indices[png] ?? indices.count
                    if indices[png] == nil {
                        try png.write(to:folder.appendingPathComponent("\(index).png"),options:.withoutOverwriting)
                        indices[png] = index
                    }
                    frames.append(Frame(elapsed:shot.0,referenceDate:shot.1,snapshotSeconds:shot.2,index:index))
                }
                let record = Film(frames:frames,reduceMotion:reduceMotion,scale:scale,
                                  width:19,height:18,nativePeriod:2*Double.pi/6.4)
                try JSONEncoder().encode(record).write(to:folder.appendingPathComponent("times.json"),
                                                        options:.withoutOverwriting)
                print("AssistantMeter \(theme) \(scale)x: \(frames.count) samples, \(indices.count) distinct, reduceMotion=\(reduceMotion)")
                XCTAssertFalse(frames.isEmpty)
            }
        }
    }
}

