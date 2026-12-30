// External stock v0.4.3 AppKit/SwiftUI sampling. Compile in the temporary
// DogSCAppTests target. Only cache an in-process view owned by this fixture.
// No display/window capture, project reads, camera, audio or posted input.
import AppKit
import Foundation
import RecorderCore
import SwiftUI
import XCTest
@testable import DogSCApp
import QuartzCore

final class RecorderCardViews: XCTestCase {
    @MainActor
    func testOriginalPickingAndRecoverySurfaces() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["DOGSC_UI_OUT"], path.hasPrefix("/") else {
            throw XCTSkip("DOGSC_UI_OUT required")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
            .appendingPathComponent("recorder-pickers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = NSApplication.shared
        let previousAppearance = app.appearance
        let previousLanguage = AppLanguageSettings.shared.selection
        defer {
            _ = AppLocalization.shared.apply(previousLanguage)
            app.appearance = previousAppearance
        }
        app.appearance = NSAppearance(named: env["DOGSC_TEST_APPEARANCE"] == "dark" ? .darkAqua : .aqua)
        _ = AppLocalization.shared.apply(env["DOGSC_TEST_LANGUAGE"] == "en" ? .english : .simplifiedChinese)
        try await scripts(folder)
        try await regions(folder)
        try await windows(folder)
    }

    @MainActor
    private func own(_ content: NSView, _ size: CGSize) -> NSWindow {
        let bounds = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.animationBehavior = .none
        window.identifier = NSUserInterfaceItemIdentifier("DogSC.RecorderCardViews.fixture")
        content.frame = bounds
        window.contentView = content
        window.setContentSize(size)
        window.ignoresMouseEvents = true
        window.setFrameOrigin(NSPoint(x:64, y:64))
        window.orderFrontRegardless()
        return window
    }

    @MainActor
    private func retire(_ window: NSWindow) {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    @MainActor
    private func host<Content: View>(_ content: Content, _ size: CGSize) -> NSWindow {
        let root = NSHostingView(rootView: content)
        root.sizingOptions = []
        return own(root, size)
    }

    @MainActor
    private func regions(_ folder: URL) async throws {
        for frameOnly in [false, true] {
            let rect = CGRect(x: 0, y: 0, width: 1280, height: 800)
            let area = CaptureAreaSelectionView(frame: rect, intent: frameOnly ? .frame : .record)
            let window = own(area, rect.size)
            defer { area.prepareForRetirement(); retire(window) }
            if !frameOnly { try await shot(window, "area-empty", folder) }
            area.restore(.init(x: 0.1875, y: 0.175, width: 0.625, height: 0.5625))
            try await shot(window, frameOnly ? "area-frame" : "area-free", folder)
            if frameOnly { continue }
            let presets = descendants(area).compactMap { $0 as? AreaPresetButton }.sorted { $0.tag < $1.tag }
            XCTAssertEqual(presets.count, 5)
            let slugs = ["free", "16x9", "1x1", "9x16", "4x3"]
            for button in presets where button.tag > 0 && button.tag < slugs.count {
                // These are precisely AreaPresetButton. Never call confirm.
                button.performClick(nil)
                try await shot(window, "area-" + slugs[button.tag], folder)
            }
            if let link = descendants(area).compactMap({ $0 as? AreaDimensionLinkButton }).first {
                link.performClick(nil)
                try await shot(window, "area-aspect-link", folder)
            }
            area.restore(.init(x: 0, y: 0, width: 1, height: 1))
            try await shot(window, "area-edges", folder)
            let success = area.beginRecordingHighlight(
                selection: NormalizedRect(x: 0.1875, y: 0.175, width: 0.625, height: 0.5625))
            XCTAssertTrue(success)
            try await shot(window, "area-highlight", folder)
        }
    }

    @MainActor
    private func windows(_ folder: URL) async throws {
        // Feed the original overlay explicit placeholder geometry. No call
        // to CaptureWindowSelector.start or SCShareableContent is needed.
        for frameOnly in [false, true] {
            let rect = CGRect(x: 0, y: 0, width: 1280, height: 800)
            let overlay = WindowSelectionOverlayView(frame: rect)
            overlay.intent = frameOnly ? .frame : .record
            let window = own(overlay, rect.size)
            defer { overlay.prepareForRetirement(); retire(window) }
            let target = CGRect(x: 240, y: 210, width: 800, height: 450)
            let samples: [(String, CGRect?, String?, Bool, Bool)] = frameOnly
                ? [("frame", target, "Sample A", true, false)]
                : [("empty",nil,nil,false,false), ("hover",target,"Sample A",false,false),
                   ("locked",target,"Sample A",true,false), ("untitled",target,nil,true,false),
                   ("edges",rect,"Sample B",true,false), ("highlight",target,nil,true,true)]
            for (name,box,title,locked,highlight) in samples {
                overlay.update(cutoutFrame: box, windowIdentity: box == nil ? nil : 7,
                    appName: box == nil ? nil : "DogSC", windowTitle: title,
                    windowSize: box?.size, appIcon: nil, showsControls: box != nil,
                    selectionLocked: locked, recordingHighlight: highlight)
                try await shot(window, "window-" + name, folder)
            }
        }
    }

    // Text.LayoutKey runs in an isolated second host. Only original fixtures,
    // never a display, an external window or a user project. The runner
    // removes the temporary print surface after measuring its text.
    @MainActor
    private func measure<V: View>(_ content: V, _ window: NSWindow, _ name: String,
                                  _ folder: URL) async throws {
        guard #available(macOS 15.0, *),
              let scratchPath = ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"],
              scratchPath.hasPrefix("/"),
              window.identifier?.rawValue == "DogSC.RecorderCardViews.fixture",
              let size = window.contentView?.bounds.size else { return }
        let scratch = URL(fileURLWithPath: scratchPath, isDirectory: true)
        let original = try Data(contentsOf: folder.appendingPathComponent(name + ".png"))
        let path = folder.appendingPathComponent(name + ".json")
        var meta = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String:Any])
        let tray = NSPanel(contentRect: NSRect(origin: CGPoint(x:64,y:64), size:size),
                           styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        tray.isReleasedWhenClosed = false
        tray.ignoresMouseEvents = true
        tray.isOpaque = false
        tray.backgroundColor = .clear
        tray.hasShadow = false
        tray.appearance = window.effectiveAppearance
        tray.orderFrontRegardless()
        defer { retire(tray) }
        let dark = window.effectiveAppearance.bestMatch(from: [.aqua,.darkAqua]) == .darkAqua
        let inventory = try await LayoutProbe().textInventory(content,tray,dark,original,scratch,name)
        meta["textInventory"] = inventory
        let json = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted,.sortedKeys])
        try json.write(to: path, options: .atomic)
    }

    @MainActor
    private func scripts(_ folder: URL) async throws {
        let suite = "DogSCExternalPickerQA." + UUID().uuidString
        let temporary = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = RecorderMemoStore(defaults: temporary)
        defer {
            store.save()
            temporary.removePersistentDomain(forName: suite)
        }
        let sample = "DogSC\nOne\nTwo\nThree\nFour\nFive\nSix\nSeven\nEight\nNine\nTen\n"
        let size = CGSize(width: 720, height: 405)
        // The speech task in StudioPrompter.swift guards a non-nil deviceID.
        // The plain setup view is never given a speech or recording device.
        let microphone = MicrophoneRecorder()
        let editing = StudioPrompter(store: store, microphone: microphone, phase: .setup,
            discarding: false, deviceID: nil, presented: .constant(true))
        let owner = host(editing, size)
        defer { retire(owner) }
        try await shot(owner,"prompter-empty",folder)
        try await measure(editing, owner, "prompter-empty", folder)
        store.text = sample
        try await shot(owner,"prompter-edit",folder)
        let reading = StudioPrompter(store: store, microphone: microphone, phase: .setup,
            discarding: false, deviceID: nil, presented: .constant(true))
        let panel = host(reading,size)
        defer { retire(panel) }
        for count in [1,2,3] {
            store.lineCount = count
            try await shot(panel,"prompter-\(count)",folder)
            try await measure(reading, panel, "prompter-\(count)", folder)
        }
    }

    @MainActor
    private func descendants(_ root: NSView) -> [NSView] {
        var result = [root]
        for child in root.subviews where !child.isHidden {
            result.append(contentsOf: descendants(child))
        }
        return result
    }

    @MainActor
    private func shot(_ window: NSWindow, _ name: String, _ folder: URL) async throws {
        try await Task.sleep(for: .milliseconds(520))
        let root = try XCTUnwrap(window.contentView)
        XCTAssertTrue(root.window === window)
        guard window.identifier?.rawValue == "DogSC.RecorderCardViews.fixture",
              window.ignoresMouseEvents else { XCTFail("Unexpected fixture window"); return }
        root.layoutSubtreeIfNeeded()
        root.displayIfNeeded()
        let bounds = root.bounds
        let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: bounds))
        root.cacheDisplay(in: bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
        var controls: [[String:Any]] = []
        for view in descendants(root) {
            let rect = root.convert(view.bounds, from: view)
            let y = root.isFlipped ? rect.minY - bounds.minY : bounds.maxY - rect.maxY
            var row: [String:Any] = [
                "class": String(describing:type(of:view)),
                "box": [rect.minX - bounds.minX, y, rect.width, rect.height],
                "id": view.accessibilityIdentifier() ?? "",
                "label": view.accessibilityLabel() ?? ""
            ]
            if let control = view as? NSControl { row["enabled"] = control.isEnabled }
            controls.append(row)
        }
        // The same NSView only. A temporary PDF gives AppKit text and path
        // positions to the runner's existing printObservations parser.
        if let scratch = ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"],
           scratch.hasPrefix("/") {
            let pdf = root.dataWithPDF(inside: bounds)
            if !pdf.isEmpty {
                try pdf.write(to: URL(fileURLWithPath: scratch, isDirectory: true)
                    .appendingPathComponent(name + "-view.pdf"), options: .atomic)
            }
        }
        let top: CGFloat = 1080
        let frame = window.convertToScreen(root.convert(bounds,to:nil))
        let row: [String:Any] = [
            "file": name + ".png", "id": window.windowNumber,
            "identifier": window.identifier?.rawValue ?? "",
            "box": [frame.minX,top-frame.maxY,frame.width,frame.height],
            "scale": window.backingScaleFactor,
            "pixelSize": [bitmap.pixelsWide,bitmap.pixelsHigh],
            "opacity": window.alphaValue, "visible": window.isVisible,
            "controls": controls
        ]
        let config: [String:Any] = [
            "source":"synthetic picker fixtures", "locale":AppLocalization.shared.locale.identifier,
            "appearance":window.effectiveAppearance.name.rawValue
        ]
        let result: [String:Any] = [
            "name":name, "windows":[row], "config": config,
            "contentSize":[bounds.width,bounds.height],
            "display":[CGFloat(1920),top],
            "coordinates":"synthetic 1920x1080 canvas and local controls, top-left points",
            "renderer":"AppKit NSView.cacheDisplay"
        ]
        let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted,.sortedKeys])
        try json.write(to:folder.appendingPathComponent(name+".json"),options:.atomic)
    }
}
