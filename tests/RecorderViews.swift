// External XCTest for stock DogSC v0.4.3. Copy this file into the temporary
// package's Tests/DogSCAppTests target. Nothing here draws or replaces a view.
import AppKit
@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import RecorderCore
import SwiftUI
import XCTest
@testable import DogSCApp

@available(macOS 15.0,*)
@MainActor
private protocol InputTextReader {
    func inspectText(_ original:Data,_ size:CGSize,_ name:String,_ dark:Bool,_ dir:URL) async throws -> [String:Any]
}

@available(macOS 15.0,*)
extension NSHostingController: InputTextReader {
    fileprivate func inspectText(_ original:Data,_ size:CGSize,_ name:String,_ dark:Bool,_ dir:URL) async throws -> [String:Any] {
        let tray=NSPanel(contentRect:NSRect(origin:.init(x:64,y:64),size:size),
                         styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        tray.isReleasedWhenClosed=false
        tray.ignoresMouseEvents=true
        tray.isOpaque=false
        tray.backgroundColor = .clear
        tray.orderFrontRegardless()
        defer {tray.orderOut(nil);tray.close()}
        return try await LayoutProbe().textInventory(rootView,tray,dark,original,dir,name)
    }
}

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
        let english = ProcessInfo.processInfo.environment["DOGSC_TEST_LANGUAGE"] == "en"
        _ = AppLocalization.shared.apply(english ? .english : .simplifiedChinese)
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
            if !screenReady { try await inspectStates(owner.window, "bar-" + name, model, folder) }
            for menu in menus where !screenReady || menu == "destination" {
                let suffix = screenReady ? "-ready" : ""
                try await popover(owner.window, menu, "menu-" + name + "-" + menu + suffix, model, folder)
            }
            if mode == .window && !screenReady {
                // Exercise the retained selection after a cancelled lead-in.
                // Only an in-memory setup target is materialized. No picker,
                // real window discovery, process query, or recording is run.
                let original = model.configuration
                defer { setup.replaceConfiguration(original) }
                for (tag, enabled, appOnly) in [
                    ("empty-muted", false, false),
                    ("confirmed-all", true, false),
                    ("confirmed-app", true, true),
                    ("confirmed-muted", false, true)
                ] {
                    var config = original
                    if tag != "empty-muted" {
                        let target = CaptureSelectionTarget.window(
                            id: 42, name: "Sample",
                            applicationBundleIdentifier: "org.example.synthetic",
                            applicationName: "Sample App"
                        )
                        config = target.materializing(in: original)
                    }
                    config.recordsSystemAudio = enabled
                    config.systemAudioScope = appOnly ? .selectedApplication : .all
                    setup.replaceConfiguration(config)
                    try await settle(330)
                    try await popover(owner.window, "system-audio",
                                      "menu-window-system-audio-" + tag, model, folder)
                }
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
        try await recordingFeatures(owner.window,model,folder)
        model.startedAt = Date().addingTimeInterval(-42)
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
        try await settle(420)
        try await cameraSurfaces(model, folder)
        try await notice(model, folder)
        try await reviewSurfaces(model, folder)
    }

    @MainActor
    private func recordingFeatures(_ window: NSWindow, _ model: AppModel, _ folder: URL) async throws {
        // Use only the rendering model. No pointer stream, keystrokes, event
        // monitors, global hooks, microphone or camera are started.
        guard model.phase == .recording, model.recordingRuns.active == nil else { return }
        let signal = model.pointerRecorder.keyboardSignal
        signal.enabled = true
        defer { signal.enabled = false; signal.clear() }
        model.startedAt = Date().addingTimeInterval(-41)
        try await settle(570)
        try snapshot(window, "bar-keyboard", model, folder)
        signal.update(at: 1, recorded: true)
        model.startedAt = Date().addingTimeInterval(-41)
        try await settle(390)
        try snapshot(window, "bar-keyboard-lit", model, folder)
        signal.update(at: 2, recorded: false, secureInput: true)
        model.startedAt = Date().addingTimeInterval(-41)
        try await settle(390)
        try snapshot(window, "bar-keyboard-secure", model, folder)
        signal.unavailable(.monitor)
        model.startedAt = Date().addingTimeInterval(-41)
        try await settle(390)
        try snapshot(window, "bar-keyboard-unavailable", model, folder)
        signal.clear()
        signal.enabled = false
        try await settle(530)
        // RecordingTakeAction.confirmation requires a generation ID. This is
        // the pure value type in RecordingRun.swift, not the capture engine.
        // Install a token for the synchronous factory calls only, release it
        // before rendering, and never execute any dialog action.
        let config = CaptureConfiguration(recordsSystemAudio: false, recordsMicrophone: false,
                                          recordsCamera: true, cameraDeviceID: "fixture-no-device")
        let plan = try RecordingPlan(cameraOnly: config)
        let token = model.recordingRuns.begin(plan)
        let dialogs = [("restart",RecordingTakeAction.restart.confirmation(for: model)),
                       ("discard",RecordingTakeAction.discard.confirmation(for: model))]
        let removed = model.recordingRuns.end(token.id)
        XCTAssertTrue(removed?.startedTracks.isEmpty == true)
        for (name, value) in dialogs {
            let dialog = try XCTUnwrap(value)
            let card = AppDialogCard(dialog: dialog, input: AppDialogInput(""), width: 340, respond: { _ in })
            let host = NSHostingController(rootView: card)
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel],
                                backing: .buffered, defer: false)
            defer { panel.close() }
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.identifier = NSUserInterfaceItemIdentifier("dogsc.app-dialog")
            panel.ignoresMouseEvents = true
            panel.contentViewController = host
            host.view.layoutSubtreeIfNeeded()
            let size = host.view.fittingSize
            panel.setFrame(NSRect(x: window.frame.midX-size.width/2, y: window.frame.midY-size.height/2,
                                  width:size.width, height:size.height),display:false)
            host.view.layoutSubtreeIfNeeded()
            AppWindowSurface.clip(host.view, radius: EditorInterfaceRadius.floating)
            panel.orderFrontRegardless()
            try await settle(460)
            try snapshot(panel, "confirm-" + name, model, folder)
        }
    }

    /// These display-only phases reuse the editing model. Never present an
    /// AppDelegate, select a device or send a recording/menu command.
    @MainActor
    private func cameraSurfaces(_ model: AppModel, _ folder: URL) async throws {
        guard !model.configuration.recordsMicrophone, !model.configuration.recordsCamera,
              model.recordingRuns.active == nil, !model.cameraStudioIsPresented else { return }
        let screen = NSScreen.main
        let settings = UserDefaults.standard
        let shapeKey = AppPreferences.recordingCameraPreviewShapeKey
        let visibleKey = AppPreferences.recordingCameraPreviewVisibleKey
        let oldShape = settings.object(forKey: shapeKey)
        let oldVisible = settings.object(forKey: visibleKey)
        let oldFrame = settings.object(forKey: "NSWindow Frame DogSC.CameraStudio")
        let oldOpen = settings.object(forKey: "cameraStudio.prompter.open")
        let oldPhase = model.phase
        let oldStage = model.recorderTransitionStage
        let oldError = model.errorMessage
        defer {
            settings.set(oldShape, forKey: shapeKey)
            settings.set(oldVisible, forKey: visibleKey)
            settings.set(oldFrame, forKey: "NSWindow Frame DogSC.CameraStudio")
            settings.set(oldOpen, forKey: "cameraStudio.prompter.open")
            model.phase = oldPhase
            model.recorderTransitionStage = oldStage
            model.errorMessage = oldError
        }
        settings.set(true, forKey: visibleKey)
        for (shape, label) in [(RecordingCameraPreviewShape.circle, "circle"),
                                (.roundedSquare, "square"), (.sourceAspect, "source")] {
            settings.set(shape.rawValue, forKey: shapeKey)
            let preview = CameraPreviewWindowController()
            defer { preview.releaseResources() }
            preview.updateSourceSize(width: 640, height: 360)
            preview.showConnecting(deviceName: "DogSC")
            try await settle(340)
            guard let panel = NSApplication.shared.windows.first(where: {
                $0.isVisible && $0.identifier == cameraPreviewWindowIdentifier
            }) else { continue }
            try snapshot(panel, "camera-connecting-" + label, model, folder)
            preview.showDisconnected(deviceName: "DogSC")
            try await settle(310)
            try snapshot(panel, "camera-disconnected-" + label, model, folder)
        }
        model.phase = .setup
        model.recorderTransitionStage = .idle
        model.isRecordingPaused = false
        model.pauseStartedAt = nil
        model.errorMessage = nil
        settings.removeObject(forKey: "NSWindow Frame DogSC.CameraStudio")
        settings.set(false, forKey: "cameraStudio.prompter.open")
        let studio = CameraStudioWindowController(model: model, screen: screen)
        let window = try XCTUnwrap(studio.window)
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.delegate = nil
            window.close()
        }
        window.orderFrontRegardless()
        try await settle(620)
        try snapshot(window, "camera-studio", model, folder)
        if RecorderMemoController.shared.store.text.isEmpty {
            settings.set(true, forKey: "cameraStudio.prompter.open")
            try await settle(480)
            try snapshot(window, "camera-studio-prompter", model, folder)
            settings.set(false, forKey: "cameraStudio.prompter.open")
            try await settle(420)
        }
        model.errorMessage = appLocalized("设备已断开")
        try await settle(340)
        try snapshot(window, "camera-studio-error", model, folder)
        model.errorMessage = nil
        model.phase = .preparing
        model.recorderTransitionStage = .checkingPermissions
        try await settle(390)
        try snapshot(window, "camera-studio-checking", model, folder)
        model.recorderTransitionStage = .countdown(3)
        try await settle(420)
        try snapshot(window, "camera-studio-countdown", model, folder)
        model.recorderTransitionStage = .idle
        model.phase = .recording
        model.startedAt = Date().addingTimeInterval(-41)
        try await settle(730)
        try snapshot(window, "camera-studio-recording", model, folder)
        model.pauseStartedAt = Date()
        model.isRecordingPaused = true
        try await settle(460)
        try snapshot(window, "camera-studio-paused", model, folder)
        model.isRecordingPaused = false
        model.pauseStartedAt = nil
        model.phase = .finishing
        model.recorderTransitionStage = .finalizingTracks
        try await settle(400)
        try snapshot(window, "camera-studio-finishing", model, folder)
        model.recorderTransitionStage = .idle
        model.phase = .setup
        try await settle(420)
        // The only control pressed is the original camera settings button
        // (CameraStudio.swift:266-279). Only this exact stock empty fixture.
        if let root = window.contentView, window.identifier?.rawValue == "recorder.cameraStudio",
           root.bounds.size == CGSize(width: 720, height: 515), model.phase == .setup,
           model.availableCameras.isEmpty, !model.configuration.recordsCamera,
           !model.configuration.recordsMicrophone {
            let existing = Set(NSApplication.shared.windows.filter { $0.isVisible }.map { $0.windowNumber })
            if clickInOwnWindow(window, root: root, point: NSPoint(x:686, y:31)) {
                try await settle(610)
                try snapshot(window, "camera-studio-settings-owner", model, folder)
                if let pop = NSApplication.shared.windows.first(where: {
                    $0.isVisible && !existing.contains($0.windowNumber) &&
                    ($0.parent === window || window.childWindows?.contains($0) == true) &&
                    $0.contentView.map { (280...340).contains(Int($0.bounds.width)) } == true
                }) {
                    try snapshot(pop, "camera-studio-settings", model, folder)
                }
            }
        }
    }

    /// Generate four seconds of solid black in the test's temporary directory.
    /// No audio input or external assets are attached to this file.
    @MainActor
    private func silentMovie(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                         kCVPixelBufferWidthKey as String: 640,
                                         kCVPixelBufferHeightKey as String: 360])
        let failed = NSError(domain:"DogSCExternalQA", code: 1)
        guard writer.canAdd(video) else { throw failed }
        writer.add(video)
        guard writer.startWriting() else { throw writer.error ?? failed }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess,
              let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw failed }
        guard let data = CVPixelBufferGetBaseAddress(buffer) else {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            throw failed
        }
        let count = CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer) / 4
        data.initializeMemory(as: UInt32.self, repeating: 0xff000000, count: count)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for index in 0..<8 {
            for _ in 0..<160 {
                if video.isReadyForMoreMediaData || writer.status != .writing { break }
                try await settle(15)
            }
            guard video.isReadyForMoreMediaData,
                  adaptor.append(buffer, withPresentationTime: CMTime(value:Int64(index), timescale:2))
            else { throw writer.error ?? failed }
        }
        writer.endSession(atSourceTime: CMTime(value:4, timescale:1))
        video.markAsFinished()
        writer.finishWriting { }
        for _ in 0..<240 {
            if writer.status != .writing { break }
            try await settle(15)
        }
        guard writer.status == .completed else { throw writer.error ?? failed }
    }

    @MainActor
    private func reviewSurfaces(_ model: AppModel, _ folder: URL) async throws {
        guard model.recordingRuns.active == nil, model.currentSession == nil, model.recordingURL == nil else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await silentMovie(url)
        let originalProject = model.project
        let oldPhase = model.phase
        let oldStage = model.recorderTransitionStage
        let oldError = model.errorMessage
        let owner = RecordingCompletionWindowController()
        defer {
            owner.close()
            model.phase = oldPhase
            model.errorMessage = oldError
            model.recorderTransitionStage = oldStage
            model.recordingURL = nil
            model.project = originalProject
        }
        model.phase = .recordingComplete
        model.recorderTransitionStage = .idle
        model.recordingURL = url
        model.project.title = "DogSC"
        model.errorMessage = nil
        owner.show(model: model, preferredScreen: NSScreen.main)
        try await settle(1240)
        let panel = try XCTUnwrap(NSApplication.shared.windows.first {
            $0.isVisible && $0.identifier == RecordingCompletionWindowController.windowIdentifier
        })
        try snapshot(panel, "review", model, folder)
        model.errorMessage = appLocalized("设备已断开")
        try await settle(600)
        try snapshot(panel, "review-error", model, folder)
        model.errorMessage = nil
        try await settle(460)
        // Access the test controller's own published model, never invoke
        // save/discard/open or initiate a real recording resolution.
        guard let card = Mirror(reflecting: owner).children.first(where: {
            $0.label == "card"
        })?.value as? RecordingCompletionCardModel else { return }
        defer { card.state = .take }
        if let source = model.sourceForReview {
            card.playback.loadRecording(source, audio: model.project.audio, camera: model.project.camera)
            for _ in 0..<72 {
                if card.playback.duration > 0 || card.playback.loadError != nil { break }
                try await settle(45)
            }
            if card.playback.duration > 0 {
                try await settle(200)
                try snapshot(panel, "review-seek", model, folder)
                card.playback.play()
                try await settle(340)
                try snapshot(panel, "review-playing", model, folder)
            }
            card.playback.unload()
        }
        // Toggling the empty error triggers the original size callback.
        // Only presentation values change. There is no workspace on disk.
        card.state = .saved(name:"DogSC", folder:"DogSC", url:url)
        model.errorMessage = ""
        try await settle(620)
        try snapshot(panel, "review-saved", model, folder)
        card.state = .trashed(name:"DogSC")
        model.errorMessage = nil
        try await settle(610)
        try snapshot(panel, "review-trashed", model, folder)
    }

    @MainActor
    private func notice(_ model: AppModel, _ folder: URL) async throws {
        let warning = MicrophoneInterruptionNotice()
        defer { warning.dismiss() }
        warning.show(reason: appLocalized("设备已断开"))
        try await settle(360)
        if let panel = warning.panel { try snapshot(panel, "microphone-interruption", model, folder) }
    }

    @MainActor
    private func settle(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    // Only move within the disposable runner's own test surfaces. Exercise
    // the SwiftUI press binding without triggering any capture or picker.
    @MainActor
    private func inspectStates(_ panel:NSWindow,_ name:String,_ model:AppModel,_ folder:URL) async throws {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              let root=panel.contentView, panel.isVisible, model.recordingRuns.active == nil,
              let screen=NSScreen.screens.first else {return}
        let controls = allViews(root).compactMap { $0 as? RecorderMenuButtonNSView }
        let origin=NSEvent.mouseLocation
        defer { CGWarpMouseCursorPosition(CGPoint(x:origin.x,y:screen.frame.maxY-origin.y)) }
        for (i,item) in controls.enumerated() where item.isEnabled && !item.visibleRect.isEmpty {
            let inside=item.convert(CGPoint(x:item.bounds.midX,y:item.bounds.midY),to:nil)
            let p=panel.convertPoint(toScreen:inside)
            guard panel.frame.contains(p), screen.frame.contains(p) else {continue}
            CGWarpMouseCursorPosition(CGPoint(x:p.x,y:screen.frame.maxY-p.y))
            controls.forEach{$0.refreshHoverState()}
            try await settle(200)
            let key=name + "-state-" + String(i)
            try snapshot(panel,key+"-hover",model,folder)
            if let press = item.onPressChange {
                press(true)
                defer {press(false)}
                try await settle(140)
                try snapshot(panel,key+"-press",model,folder)
            }
        }
        XCTAssertNil(model.recordingRuns.active)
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
        if !name.hasSuffix("-ready") {try await inspectStates(panel, name, model, folder)}
        if menu == "microphone" || menu == "camera" || menu == "system-audio" {
            try await inspectInput(panel,name,model,folder)
        }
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
        } else if menu == "microphone" {
            try await inactiveInputLists(panel, menu: menu, name: name, model, folder)
        } else if menu == "camera" {
            // This is the disclosure below the divider. Never touch the
            // toggle, camera studio launcher or either device input.
            if localDisclosure(panel, menu: menu, width: 266, height: 32, minY: 52) {
                try await settle(710)
                try snapshot(panel, name + "-devices", model, folder)
                try await inactiveInputLists(panel, menu: menu, name: name, model, folder)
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
                  $0 is RecorderMenuButtonNSView && ["项目",appLocalized("项目"),"Projects"].contains($0.accessibilityLabel() ?? "")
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
    private func inspectInput(_ panel:NSWindow,_ name:String,_ model:AppModel,_ folder:URL) async throws {
        guard #available(macOS 15.0,*), let dir=ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"],
              !model.configuration.recordsCamera, !model.configuration.recordsMicrophone,
              model.recordingRuns.active == nil, let view=panel.contentView,
              let input=panel.contentViewController as? InputTextReader else {return}
        let path=folder.appendingPathComponent(name+".json")
        let original=try Data(contentsOf:folder.appendingPathComponent(name+".png"))
        var meta=try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(contentsOf:path)) as? [String:Any])
        let dark=ProcessInfo.processInfo.environment["DOGSC_TEST_APPEARANCE"] == "dark"
        let scratch=URL(fileURLWithPath:dir,isDirectory:true)
        meta["textInventory"]=try await input.inspectText(original,view.bounds.size,name,dark,scratch)
        if name=="menu-display-microphone" {
            let sample=Text("Sample App\nSample App").font(.appUI(size:11,weight:.regular)).frame(width:212,height:72)
            let test=NSPanel(contentRect:NSRect(x:56,y:56,width:212,height:72),
                             styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            test.isReleasedWhenClosed=false
            test.ignoresMouseEvents=true
            test.orderFrontRegardless()
            defer {test.orderOut(nil);test.close()}
            let lines=try await LayoutProbe().textInventory(sample,test,dark,Data(),scratch,"test-line-spacing")
            meta["sampleLineSpacing"]=lines["lines"]
        }
        try JSONSerialization.data(withJSONObject:meta,options:[.sortedKeys]).write(to:path,options:.atomic)
        XCTAssertFalse(model.configuration.recordsCamera || model.configuration.recordsMicrophone)
        XCTAssertNil(model.recordingRuns.active)
    }

    @MainActor
    private func inactiveInputLists(_ panel: NSWindow, menu: String, name: String,
                                    _ model: AppModel, _ folder: URL) async throws {
        // Update only the in-memory @Published lists feeding RecorderInputPopover.
        // Never call the select, enable, preview, meter or discovery methods.
        guard (menu == "camera" || menu == "microphone"),
              panel.identifier?.rawValue == "recorder.popover." + menu,
              model.availableCameras.isEmpty, model.availableMicrophones.isEmpty,
              !model.configuration.recordsCamera, !model.configuration.recordsMicrophone,
              model.recordingRuns.active == nil else { return }
        defer {
            model.availableCameras = []
            model.availableMicrophones = []
        }
        let kind = menu == "camera" ? "Camera" : "Microphone"
        let names = ["Sample " + kind, "USB " + kind + " 2",
                     "Sample Studio " + kind + " (Synthetic USB Input with a Long Display Name)",
                     "USB " + kind + " 4", "USB " + kind + " 5", "USB " + kind + " 6"]
        for count in [2, 6] {
            let devices = names.prefix(count).enumerated().map { index, label in
                CaptureDeviceInfo(id: "fixture-" + menu + "-" + String(index), name: label)
            }
            if menu == "camera" { model.availableCameras = devices }
            else { model.availableMicrophones = devices }
            try await settle(530)
            XCTAssertFalse(model.configuration.recordsCamera || model.configuration.recordsMicrophone)
            XCTAssertNil(model.recordingRuns.active)
            try snapshot(panel, name + "-inactive-" + String(count), model, folder)
        }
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
            "purpose": "editing", "scenario": name, "file": file,
            "source": name.contains("-inactive-") ? "synthetic input list" : "empty providers",
            "inMemoryCameraCount": model.availableCameras.count,
            "inMemoryMicrophoneCount": model.availableMicrophones.count,
            "captureStarted": model.recordingRuns.active != nil, "screenPermission": model.captureReadiness.hasScreenRecordingPermission,
            "microphone": config.recordsMicrophone, "camera": config.recordsCamera,
            "systemAudioPreference": config.recordsSystemAudio, "frameRate": config.captureFrameRate.rawValue,
            "codec": config.captureCodec.rawValue, "mode": UserDefaults.standard.string(forKey: RecorderSourceMode.preferenceKey) ?? "",
            "phase": String(describing: model.phase), "paused": model.isRecordingPaused,
            "stage": String(describing: model.recorderTransitionStage), "locale": AppLocalization.shared.locale.identifier,
            "appearance": window.effectiveAppearance.name.rawValue,
            "localizedFileLabel": appLocalized("文件与画质")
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
