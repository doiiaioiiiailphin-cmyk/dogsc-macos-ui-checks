// External XCTest for stock DogSC v0.4.3. Copy this file into the temporary
// package's Tests/DogSCAppTests target. Nothing here draws or replaces a view.
import AppKit
import Foundation
import RecorderCore
import XCTest
@testable import DogSCApp

final class RecorderViews: XCTestCase {
    @MainActor
    func testOriginalRecorderSurfaces() async throws {
        try await render(screenReady: false)
        try await render(screenReady: true)
    }

    @MainActor
    private func render(screenReady: Bool) async throws {
        guard let path = ProcessInfo.processInfo.environment["DOGSC_UI_OUT"], path.hasPrefix("/") else {
            throw XCTSkip("DOGSC_UI_OUT required")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
            .appendingPathComponent("recorder-views", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = NSApplication.shared
        let appearance = app.appearance
        let store = UserDefaults.standard
        let key = RecorderSourceMode.preferenceKey
        let frameKey = RecorderPanelPolicy.savedFrameKey
        let oldMode = store.object(forKey: key)
        let oldFrame = store.object(forKey: frameKey)
        let oldBeauty = store.object(forKey: "recording.camera-beauty")
        let language = AppLanguageSettings.shared.selection
        defer {
            store.set(oldMode, forKey: key)
            store.set(oldFrame, forKey: frameKey)
            store.set(oldBeauty, forKey: "recording.camera-beauty")
            _ = AppLocalization.shared.apply(language)
            app.appearance = appearance
        }
        let dark = ProcessInfo.processInfo.environment["DOGSC_TEST_APPEARANCE"] == "dark"
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        _ = AppLocalization.shared.apply(.simplifiedChinese)
        store.set(CaptureSource.display.rawValue, forKey: key)
        let providers = CaptureSetupProviders(
            displays: { [] }, windows: { [] }, screenDevices: { [] },
            readiness: { config, _ in
                CaptureReadiness(hasScreenRecordingPermission: screenReady, availableDiskBytes: nil,
                    estimatedOneMinuteBytes: 0, displayRefreshRate: nil, targetFrameRate: config.captureFrameRate)
            },
            hasScreenRecordingPermission: { screenReady },
            inputDevices: { CaptureDeviceCatalog.Snapshot(screenDevices: [], cameras: [], microphones: []) }
        )
        let setup = CaptureSetupController(
            configuration: CaptureConfiguration(recordsMicrophone: false, recordsCamera: false),
            providers: providers, isDesignReview: true
        )
        // The editor-only AppModel excludes all live-input callbacks and
        // rejects recording starts. No app delegate, privacy prompt or device.
        let model = AppModel(workspace: ProjectWorkspace(), captureSetup: setup, purpose: .editing)
        let owner = RecorderPanelController(model: model, activateApplication: {})
        defer {
            RecorderPopoverPresenter.shared.dismiss()
            owner.shutdown()
        }
        owner.present(phase: .setup)
        try await settle(920)
        if !screenReady {
            try snapshot(owner.window, "bar-display", model, folder)
            try await memo(owner.window, model, folder)
        }
        let modes: [(CaptureSource, String, [String])] = [
            (.display, "display", ["microphone", "camera", "system-audio", "destination"]),
            (.window, "window", ["system-audio", "destination"]),
            (.area, "region", ["destination"]),
            (.device, "device", ["system-audio", "destination"]),
            (.cameraOnly, "camera", ["camera-beauty", "destination"])
        ]
        for (mode, name, menus) in modes {
            if screenReady && !mode.capturesDesktop { break }
            if mode != .display {
                let views = allViews(try XCTUnwrap(owner.window.contentView))
                let wheel = try XCTUnwrap(views.compactMap { $0 as? RecorderModeWheelInput.WheelView }.first)
                let stepped = wheel.accessibilityPerformIncrement()
                XCTAssertTrue(stepped)
                try await settle(620)
                if !screenReady { try snapshot(owner.window, "bar-" + name, model, folder) }
            }
            let current = store.string(forKey: key)
            XCTAssertEqual(current, mode.rawValue)
            for menu in menus where !screenReady || menu == "destination" {
                let suffix = screenReady ? "-ready" : ""
                try await popover(owner.window, menu, "menu-" + name + "-" + menu + suffix, model, folder)
            }
        }
        // This is only a second in-memory readiness value. Neither model
        // asks TCC for permission, opens a device or enters a real take.
        if screenReady { return }
        model.phase = .preparing
        model.recorderTransitionStage = .checkingPermissions
        owner.present(phase: model.phase)
        try await settle(740)
        try snapshot(owner.window, "bar-checking", model, folder)
        for seconds in [3, 2, 1] {
            model.recorderTransitionStage = .countdown(seconds)
            try await settle(710)
            try snapshot(owner.window, "bar-countdown-\(seconds)", model, folder)
        }
        model.recorderTransitionStage = .idle
        model.phase = .recording
        model.startedAt = Date().addingTimeInterval(-41)
        owner.present(phase: model.phase)
        try await settle(820)
        try snapshot(owner.window, "bar-recording", model, folder)
        try await popover(owner.window, "recording-more", "menu-recording-more", model, folder)
        model.isRecordingPaused = true
        model.pauseStartedAt = Date()
        try await settle(600)
        try snapshot(owner.window, "bar-paused", model, folder)
        if let root = owner.window.contentView, Int(root.bounds.width)==300,
           Int(root.bounds.height)==48, allViews(root).contains(where: {
               $0.accessibilityIdentifier() == "recorder.recording.stop"
           }), clickInOwnWindow(owner.window, root: root, point: NSPoint(x:53,y:24)) {
            try await settle(720)
            if Int(root.bounds.width) == 162 {
                try snapshot(owner.window, "bar-paused-mini", model, folder)
                model.isRecordingPaused = false
                model.pauseStartedAt = nil
                model.startedAt = Date().addingTimeInterval(-41)
                try await settle(700)
                try snapshot(owner.window, "bar-recording-mini", model, folder)
            }
        }
        model.phase = .finishing
        model.recorderTransitionStage = .finalizingTracks
        owner.present(phase: model.phase)
        try await settle(740)
        try snapshot(owner.window, "bar-finishing", model, folder)
        model.recorderTransitionStage = .savingProject
        try await settle(570)
        try snapshot(owner.window, "bar-saving", model, folder)
        model.phase = .editor
        owner.hide()
    }

    @MainActor
    private func settle(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    @MainActor
    private func allViews(_ root: NSView) -> [NSView] {
        var found = [root]
        for view in root.subviews where !view.isHidden {
            found.append(contentsOf: allViews(view))
        }
        return found
    }

    @MainActor
    private func popover(_ window: NSWindow, _ menu: String, _ name: String,
                         _ model: AppModel, _ folder: URL) async throws {
        // Only the stock NSButtons whose coordinator opens a tray may run.
        let safe = ["microphone", "camera", "system-audio", "camera-beauty", "destination", "recording-more"]
        guard safe.contains(menu) else { XCTFail("Unexpected menu"); return }
        let views = allViews(try XCTUnwrap(window.contentView))
        let button = views.compactMap { $0 as? RecorderMenuButtonNSView }.first {
            $0.accessibilityIdentifier() == "recorder.config." + menu
        }
        guard let button else { XCTFail("No trigger: " + name); return }
        defer { RecorderPopoverPresenter.shared.dismiss() }
        button.performClick(nil)
        try await settle(760)
        guard let panel = window.childWindows?.first(where: {
            $0.identifier?.rawValue == "recorder.popover." + menu && $0.isVisible
        }) else { XCTFail("No popover: " + name); return }
        try snapshot(panel, name, model, folder)
        try snapshot(window, name + "-owner", model, folder)
        if name.hasSuffix("-ready") { return }
        if menu == "destination", let root = panel.contentView {
            if let scroll = allViews(root).compactMap({ $0 as? NSScrollView }).first,
               let doc = scroll.documentView, doc.bounds.height > scroll.contentSize.height + 2 {
                let bottom = doc.bounds.maxY - scroll.contentSize.height
                scroll.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? bottom : 0))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await settle(400)
                try snapshot(panel, name + "-lower", model, folder)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? 0 : bottom))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await settle(260)
            }
            // SwiftUI's own File & Quality drill-in. Do not click the child
            // folder action, which would open a native file panel.
            let file = try XCTUnwrap(allViews(root).compactMap { $0 as? RecorderMenuButtonNSView }.first {
                $0.accessibilityLabel() == appLocalized("文件与画质")
            })
            file.performClick(nil)
            try await settle(720)
            let child = name + "-file"
            try snapshot(panel, child, model, folder)
            if name != "menu-device-destination" {
                // On this *child* page the only full-width 288x36 SwiftUI
                // button is the disclosure for the resolution choices.
                if localDisclosure(panel, menu: menu, width: 288, height: 36, minY: 162) {
                    try await settle(730)
                    try snapshot(panel, child + "-quality", model, folder)
                }
            }
        } else if menu == "camera" {
            // This is the disclosure below the divider. Never touch the
            // toggle, camera studio launcher or either device input.
            if localDisclosure(panel, menu: menu, width: 266, height: 32, minY: 52) {
                try await settle(710)
                try snapshot(panel, name + "-devices", model, folder)
            }
        } else if menu == "camera-beauty" {
            let saved = model.recordingCameraBeauty
            model.setRecordingBeautyEnabled(true)
            try await settle(640)
            try snapshot(panel, name + "-sliders", model, folder)
            model.recordingCameraBeauty = saved
            try await settle(410)
        }
    }

    @MainActor
    private func localDisclosure(_ panel: NSWindow, menu: String,
                                 width: CGFloat, height: CGFloat, minY: CGFloat) -> Bool {
        guard menu == "destination" || menu == "camera",
              panel.identifier?.rawValue == "recorder.popover." + menu,
              let root = panel.contentView else { return false }
        let targets = allViews(root).filter { view in
            let r = root.convert(view.bounds, from: view)
            let top = root.isFlipped ? r.minY : root.bounds.maxY - r.maxY
            return String(describing: type(of: view)) == "KeyViewProxy"
                && abs(r.width - width) < 1 && abs(r.height - height) < 1
                && top >= minY && top < minY + 60 && root.bounds.contains(r)
        }
        if targets.count == 1, let view = targets.first {
            let center = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
            return clickInOwnWindow(panel, root: root, point: view.convert(center, to: nil))
        }
        // The file child's original SwiftUI buttons may not export a
        // KeyViewProxy. Check the complete child dimensions plus file field
        // and app target against the stock 26.7.3 layout before this fallback.
        guard menu == "destination", Int(root.bounds.width) == 312,
              [234,272].contains(Int(root.bounds.height)),
              allViews(root).contains(where: { $0 is NSTextField }),
              allViews(root).contains(where: {
                  $0 is RecorderMenuButtonNSView && $0.accessibilityLabel() == "项目"
              }) else { return false }
        return clickInOwnWindow(panel, root: root, point: NSPoint(x:156,y:root.bounds.height-202))
    }

    @MainActor
    private func clickInOwnWindow(_ panel: NSWindow, root: NSView, point: NSPoint) -> Bool {
        // Send to this test's own child NSWindow only. No event tap,
        // system queue, focus transfer, accessibility privilege or cursor.
        // NSView.hitTest expects coordinates in its superview. Using flipped
        // root-local coordinates would mistake the 272 pt file child's
        // disclosure for its folder button and skip the sample.
        let hitPoint = root.superview?.convert(point, from:nil) ?? point
        guard let hit = root.hitTest(hitPoint),
              !(hit is NSControl), !(hit is NSTextView) else { return false }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
            panel.sendEvent(event)
        }
        return true
    }

    @MainActor
    private func memo(_ owner: NSWindow, _ model: AppModel, _ folder: URL) async throws {
        let suite = "DogSCExternalRecorderQA." + UUID().uuidString
        let temporary = try XCTUnwrap(UserDefaults(suiteName: suite))
        let memo = RecorderMemoController(defaults: temporary)
        defer {
            memo.shutdown()
            temporary.removePersistentDomain(forName: suite)
        }
        memo.toggle(relativeTo: owner)
        try await settle(760)
        let panel = try XCTUnwrap(NSApplication.shared.windows.first {
            $0.isVisible && $0.identifier?.rawValue == "recorder.memo.window"
        })
        try snapshot(panel, "recorder-memo", model, folder)
    }

    @MainActor
    private func snapshot(_ window: NSWindow, _ name: String, _ model: AppModel, _ folder: URL) throws {
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        root.displayIfNeeded()
        let bounds = root.bounds
        // Same NSView snapshot path as WindowAppearanceTransition.swift:101-104.
        // Never read the desktop, other windows, or another process.
        let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: bounds))
        root.cacheDisplay(in: bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let file = name + ".png"
        try png.write(to: folder.appendingPathComponent(file), options: .atomic)
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        let frame = window.convertToScreen(root.convert(bounds, to: nil))
        var controls: [[String: Any]] = []
        for view in allViews(root) {
            let rect = root.convert(view.bounds, from: view)
            let top = root.isFlipped ? rect.minY - bounds.minY : bounds.maxY - rect.maxY
            let box = [rect.minX - bounds.minX, top, rect.width, rect.height]
            var item: [String: Any] = [
                "class": String(describing: type(of: view)), "box": box,
                "id": view.accessibilityIdentifier() ?? "",
                "label": view.accessibilityLabel() ?? ""
            ]
            if let control = view as? NSControl { item["enabled"] = control.isEnabled }
            if let wheel = view as? RecorderModeWheelInput.WheelView {
                item["value"] = wheel.accessibilityValue() as? String ?? ""
            }
            controls.append(item)
        }
        let config = model.configuration
        let fixture: [String: Any] = [
            "purpose": "editing", "source": "empty providers",
            "captureStarted": model.recordingRuns.active != nil, "screenPermission": model.captureReadiness.hasScreenRecordingPermission,
            "microphone": config.recordsMicrophone, "camera": config.recordsCamera,
            "systemAudioPreference": config.recordsSystemAudio, "frameRate": config.captureFrameRate.rawValue,
            "codec": config.captureCodec.rawValue, "mode": UserDefaults.standard.string(forKey: RecorderSourceMode.preferenceKey) ?? "",
            "phase": String(describing: model.phase), "paused": model.isRecordingPaused,
            "stage": String(describing: model.recorderTransitionStage), "locale": AppLocalization.shared.locale.identifier,
            "appearance": window.effectiveAppearance.name.rawValue
        ]
        let row: [String: Any] = [
            "file": file, "id": window.windowNumber, "identifier": window.identifier?.rawValue ?? "",
            "level": window.level.rawValue, "visible": window.isVisible, "opacity": window.alphaValue,
            "box": [frame.minX, screenTop - frame.maxY, frame.width, frame.height],
            "pixelSize": [bitmap.pixelsWide, bitmap.pixelsHigh], "scale": window.backingScaleFactor,
            "controls": controls
        ]
        let manifest: [String: Any] = [
            "name": name, "windows": [row], "config": fixture,
            "display": [NSScreen.screens.first?.frame.width ?? 0, screenTop],
            "contentSize": [bounds.width, bounds.height],
            "coordinates": "window screen top-left and controls content top-left in points",
            "renderer": "AppKit NSView.cacheDisplay"
        ]
        let metadata = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try metadata.write(to: folder.appendingPathComponent(name + ".json"), options: .atomic)
        XCTAssertTrue(window.isVisible, name)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        XCTAssertGreaterThan(bitmap.pixelsHigh, 0)
        let recording = model.recordingRuns.active != nil
        XCTAssertFalse(recording, name)
    }
}
