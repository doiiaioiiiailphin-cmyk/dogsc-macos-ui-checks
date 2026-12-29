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
        let language = AppLanguageSettings.shared.selection
        defer {
            store.set(oldMode, forKey: key)
            store.set(oldFrame, forKey: frameKey)
            _ = AppLocalization.shared.apply(language)
            app.appearance = appearance
        }
        app.appearance = NSAppearance(named: .aqua)
        _ = AppLocalization.shared.apply(.simplifiedChinese)
        store.set(CaptureSource.display.rawValue, forKey: key)
        let providers = CaptureSetupProviders(
            displays: { [] }, windows: { [] }, screenDevices: { [] },
            readiness: { config, _ in
                CaptureReadiness(hasScreenRecordingPermission: false, availableDiskBytes: nil,
                    estimatedOneMinuteBytes: 0, displayRefreshRate: nil, targetFrameRate: config.captureFrameRate)
            },
            hasScreenRecordingPermission: { false },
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
        try snapshot(owner.window, "bar-display", model, folder)
        let modes: [(CaptureSource, String, [String])] = [
            (.display, "display", ["microphone", "camera", "system-audio", "destination"]),
            (.window, "window", ["system-audio", "destination"]),
            (.area, "region", ["destination"]),
            (.device, "device", ["system-audio", "destination"]),
            (.cameraOnly, "camera", ["camera-beauty", "destination"])
        ]
        for (mode, name, menus) in modes {
            if mode != .display {
                let views = allViews(try XCTUnwrap(owner.window.contentView))
                let wheel = try XCTUnwrap(views.compactMap { $0 as? RecorderModeWheelInput.WheelView }.first)
                let stepped = wheel.accessibilityPerformIncrement()
                XCTAssertTrue(stepped)
                try await settle(620)
                try snapshot(owner.window, "bar-" + name, model, folder)
            }
            let current = store.string(forKey: key)
            XCTAssertEqual(current, mode.rawValue)
            for menu in menus {
                try await popover(owner.window, menu, "menu-" + name + "-" + menu, model, folder)
            }
        }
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
