// External stock v0.4.3 AppKit/SwiftUI sampling. Compile in the temporary
// DogSCAppTests target. Only cache an in-process view owned by this fixture.
// No display/window capture, project reads, camera, audio or posted input.
import AppKit
import Foundation
import RecorderCore
import SwiftUI
import XCTest
@testable import DogSCApp

final class RecorderPickers: XCTestCase {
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
        try displayCorners(folder, dark: env["DOGSC_TEST_APPEARANCE"] == "dark")
        try await regions(folder)
        try await windows(folder)
        try await devices(folder)
        try await display(folder)
        try await guides(folder)
        try await home(folder)
        try await scripts(folder)
        try await recordingNotices(folder)
        try tourRings(folder)
        try quitLabels(folder)
    }

    @MainActor
    private func tourRings(_ folder: URL) throws {
        // Real FirstUseTourAnchorView boxes measured by the earlier
        // RecorderViews fixture. There is no window or event monitor here.
        var table: [String:Any] = [:]
        for width in [90, 115] {
            let start = CGFloat(width + 14)
            let bounds = CGRect(x: 0, y: 0, width: CGFloat(width + 268), height: 56)
            let shade = FirstUseTourShadeView(frame: bounds, kind: .recorder)
            let anchors = [
                CGRect(x: 8, y: 8, width: CGFloat(width), height: 40),
                CGRect(x: start, y: 6, width: 132, height: 44),
                CGRect(x: start + 132, y: 6, width: 44, height: 44)
            ]
            for (index, anchor) in anchors.enumerated() {
                shade.show(target: anchor, highlight: .recorderControl, glides: false)
                let ring = shade.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.last
                // An unattached NSView can defer creating its backing layer.
                // In that case use the same frame as FirstUseTour.swift:736–738.
                let expanded = anchor.insetBy(dx: -4, dy: -3)
                let available = expanded.intersection(bounds.insetBy(dx: 3, dy: 3))
                let rect = available.insetBy(dx: 0.8, dy: 0.8)
                let path = ring?.path ?? FirstUseTourHighlight.recorderControl.path(in: rect)
                var commands: [[Double]] = []
                path.applyWithBlock { element in
                    let item = element.pointee
                    let count: Int
                    switch item.type {
                    case .moveToPoint, .addLineToPoint: count = 1
                    case .addQuadCurveToPoint: count = 2
                    case .addCurveToPoint: count = 3
                    case .closeSubpath: count = 0
                    @unknown default: return
                    }
                    var row = [Double(item.type.rawValue)]
                    for n in 0..<count {
                        row.append(Double(item.points[n].x))
                        row.append(Double(item.points[n].y))
                    }
                    commands.append(row)
                }
                table["\(width)-\(index)"] = [
                    "path": commands, "width": ring?.lineWidth ?? 1.6, "opacity": ring?.strokeColor?.alpha ?? 0.84
                ] as [String:Any]
            }
        }
        let directory = folder.appendingPathComponent("shapes", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = try JSONSerialization.data(withJSONObject: table, options: [.sortedKeys])
        try bytes.write(to: directory.appendingPathComponent("tour-rings.json"), options: .atomic)
    }

    @MainActor
    private func recordingNotices(_ folder: URL) async throws {
        // Use the original view and content list without installing the
        // popover presenter's global input monitors or starting a recording.
        let app = NSApplication.shared
        let previousAppearance = app.appearance
        let previousLanguage = AppLanguageSettings.shared.selection
        defer {
            _ = AppLocalization.shared.apply(previousLanguage)
            app.appearance = previousAppearance
        }
        for (code, dark) in [("zh", false), ("zh", true), ("en", false)] {
            _ = AppLocalization.shared.apply(code == "en" ? .english : .simplifiedChinese)
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let warning = RecordingQualityWarningPresentation.make(
                recentWrittenFrames: 57, recentDroppedFrames: 3, recentElapsed: 1, totalDroppedFrames: 3)
            let content = RecorderActionList(title: warning.title, items: [
                .info(warning.recentDroppedFramesText), .info(warning.recentWriteHealthText),
                .info(warning.droppedFramesText), .separator,
                .info("可变帧率的正常降帧不会触发此提示"), .info("这是画面写入提示，与录音无关")
            ])
            let surface = content.fixedSize(horizontal: false, vertical: true)
                .recorderSurface(radius: 16)
                .environment(\.colorScheme, dark ? .dark : .light)
            let root = NSHostingView(rootView: surface)
            let size = root.fittingSize
            let window = own(root, NSSize(width: 290, height: size.height.rounded(.up)))
            let name = "quality-\(code)-" + (dark ? "dark" : "light")
            try await shot(window, name, folder)
            try await measure(surface, window, name, folder)
            retire(window)
        }
    }

    @MainActor
    private func quitLabels(_ folder: URL) throws {
        // The complete noninteractive label of the file popover's quit action,
        // RecorderConfigurationViews.swift:309–312. No Button or quit handler.
        // AppSettingsRows.swift:168–173 supplies the medium face and foreground.
        let app = NSApplication.shared
        let previousAppearance = app.appearance
        let previousLanguage = AppLanguageSettings.shared.selection
        defer {
            _ = AppLocalization.shared.apply(previousLanguage)
            app.appearance = previousAppearance
        }
        let assets = folder.appendingPathComponent("labels", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        for code in ["zh", "en"] {
            _ = AppLocalization.shared.apply(code == "en" ? .english : .simplifiedChinese)
            for dark in [false, true] {
                app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let label = HStack(spacing: 6) {
                    Image(systemName: "power").font(.system(size: 12, weight: .medium))
                    Text(appLocalized("退出DogSC")).lineLimit(1).minimumScaleFactor(0.84)
                }
                .font(.appUI(size: 13.5, weight: .medium))
                .foregroundStyle(EditorTheme.primaryText)
                .frame(height: 32)
                .fixedSize()
                .environment(\.colorScheme, dark ? .dark : .light)
                let style = dark ? "dark" : "light"
                for scale in [1, 2] {
                    let renderer = ImageRenderer(content: label.environment(\.displayScale, CGFloat(scale)))
                    renderer.scale = CGFloat(scale)
                    renderer.isOpaque = false
                    let picture = try XCTUnwrap(renderer.cgImage)
                    let bitmap = NSBitmapImageRep(cgImage: picture)
                    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    let name = "quit-\(code)-\(style)-\(scale).png"
                    try png.write(to: assets.appendingPathComponent(name), options: .atomic)
                }
            }
        }
    }

    @MainActor
    private func displayCorners(_ folder: URL, dark: Bool) throws {
        // CaptureDisplaySelection.swift, DisplaySelectionOverlay. The synthetic
        // square keeps four separate transparent corners including their shadows.
        let assets = folder.appendingPathComponent("shapes", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        for selected in [false, true] {
            let shape = CaptureViewfinder(inset: selected ? 14 : 26, arm: selected ? 42 : 30)
                .stroke(selected ? EditorTheme.accent : Color.white.opacity(0.72),
                        style: StrokeStyle(lineWidth: selected ? 3 : 2,
                                           lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.4), radius: 8)
                .frame(width: 192, height: 192)
                .padding(16)
                .environment(\.colorScheme, dark ? .dark : .light)
            for scale in [1, 2] {
                let renderer = ImageRenderer(content: shape.environment(\.displayScale, CGFloat(scale)))
                renderer.scale = CGFloat(scale)
                renderer.isOpaque = false
                let picture = try XCTUnwrap(renderer.cgImage)
                let bitmap = NSBitmapImageRep(cgImage: picture)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let label = selected ? "selected" : "idle"
                let style = dark ? "dark" : "light"
                let name = "viewfinder-\(label)-\(style)-\(scale).png"
                try png.write(to: assets.appendingPathComponent(name), options: .atomic)
            }
        }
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
        window.identifier = NSUserInterfaceItemIdentifier("DogSC.RecorderPickers.fixture")
        content.frame = bounds
        window.contentView = content
        window.setContentSize(size)
        window.center()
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

    @MainActor
    private func devices(_ folder: URL) async throws {
        let picker = IOSDeviceCaptureSelector()
        let samples = (1...6).map { CaptureDeviceInfo(id: "fixture-\($0)", name: "DogSC USB \($0)") }
        defer { picker.stop() }
        picker.start(devices: [], token: CaptureSelectionToken(rawValue: 1))
        let panel = try XCTUnwrap(NSApplication.shared.windows.first {
            $0.isVisible && $0.identifier?.rawValue == "cn.laogou.dogsc.device-picker"
        })
        panel.appearance = NSApplication.shared.appearance
        try await shot(panel,"device-empty",folder)
        picker.updateDevices(Array(samples.prefix(2)))
        try await shot(panel,"device-two",folder)
        // Dispatch a single local selection arrow to our own NSApplication.
        // onStart, onRefresh and onSelect all remain nil.
        let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}",
            isARepeat: false, keyCode: 125))
        if down.window === panel { NSApplication.shared.sendEvent(down) }
        try await shot(panel,"device-selected",folder)
        picker.updateDevices(samples)
        try await shot(panel,"device-six",folder)
        picker.updateDevices(Array(samples.suffix(1)))
        try await shot(panel,"device-lost",folder)
    }

    @MainActor
    private func display(_ folder: URL) async throws {
        // Only public screen geometry is necessary to let the selector
        // instantiate the matching panel. Its synthetic description is ours.
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let token = try XCTUnwrap(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
        let name = "DogSC"
        let display = CaptureDisplay(id: token.uint32Value, name: name, width: Int(screen.frame.width),
                                     height: Int(screen.frame.height), refreshRate: 60)
        let picker = CaptureDisplaySelector()
        defer { picker.stop() }
        picker.start(displays: [display], token: CaptureSelectionToken(rawValue: 2))
        let panel = try XCTUnwrap(NSApplication.shared.windows.first {
            $0.isVisible && String(describing: type(of: $0)) == "DisplaySelectionPanel"
        })
        try await shot(panel,"display-selected",folder)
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
              window.identifier?.rawValue == "DogSC.RecorderPickers.fixture",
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
    private func guides(_ folder: URL) async throws {
        for kind in [FirstUseTourKind.recorder, .permissions] {
            for (index, step) in kind.steps.enumerated() {
                let card = FirstUseTourCard(kind: kind, step: step, index: index, count: kind.steps.count,
                    onPrevious: {}, onNext: {}, onSkip: {})
                let view = NSHostingView(rootView: card.frame(width: 302).appControlFocusAppearance())
                let h = ceil(max(138, view.fittingSize.height))
                let window = own(view, CGSize(width: 302, height: h))
                defer { retire(window) }
                let name = "tour-\(kind.rawValue)-\(index + 1)"
                try await shot(window, name, folder)
                try await measure(view.rootView, window, name, folder)
            }
        }
    }

    @MainActor
    private func home(_ folder: URL) async throws {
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
            providers: providers, isDesignReview: true)
        let model = AppModel(workspace: ProjectWorkspace(), captureSetup: setup, purpose: .editing)
        model.recentProjects = []
        let state = PermissionOnboardingPresentation()
        // isTourReady=false prevents the real permission polling task. No
        // callbacks can enter System Settings, request access or open projects.
        state.isTourReady = false
        let home = RequiredRecordingPermissionView(model: model, presentation: state)
        let window = host(home, DogLanding.card)
        defer { retire(window) }
        try await shot(window,"welcome-plain",folder)
        try await measure(home, window, "welcome-plain", folder)
        state.isOpeningProject = true
        try await shot(window,"welcome-opening",folder)
        state.isOpeningProject = false
        model.recentProjects = [folder.appendingPathComponent("DogSC One.dogscproject")]
        try await shot(window,"welcome-resume",folder)
        model.recentProjects.append(folder.appendingPathComponent("DogSC Two.dogscproject"))
        try await shot(window,"welcome-recent",folder)
        state.isOpeningProject = true
        try await shot(window,"welcome-reopening",folder)
        state.isOpeningProject = false
        state.openError = .init(name: "DogSC One", message: CocoaError(.fileNoSuchFile).localizedDescription)
        try await shot(window,"welcome-open-error",folder)
        state.isOpeningProject = true
        try await shot(window,"welcome-retrying",folder)
        state.isOpeningProject = false
        state.openError = nil
        model.recentProjects = []
        let review = RequiredRecordingPermissionView(model: model, presentation: state, isReview: true)
        let reviewWindow = host(review, DogLanding.card)
        defer { retire(reviewWindow) }
        try await shot(reviewWindow,"welcome-review",folder)
        try await measure(review, reviewWindow, "welcome-review", folder)
        state.showsAccess = true
        try await shot(reviewWindow,"welcome-access-review",folder)
        try await measure(review, reviewWindow, "welcome-access-review", folder)
        let recording = model.recordingRuns.active != nil
        XCTAssertFalse(recording)
    }

    @MainActor
    private func scripts(_ folder: URL) async throws {
        let suite = "DogSCExternalPickerQA." + UUID().uuidString
        let temporary = try XCTUnwrap(UserDefaults(suiteName: suite))
        let memo = RecorderMemoController(defaults: temporary)
        defer {
            memo.shutdown()
            temporary.removePersistentDomain(forName: suite)
        }
        let sample = "DogSC\nOne\nTwo\nThree\nFour\nFive\nSix\nSeven\nEight\nNine\nTen\n"
        let store = memo.store
        let size = CGSize(width: 720, height: 405)
        // The speech task in StudioPrompter.swift guards a non-nil deviceID.
        // The plain setup view is never given a speech or recording device.
        let microphone = MicrophoneRecorder()
        let editing = StudioPrompter(store: store, microphone: microphone, phase: .setup,
            discarding: false, deviceID: nil, presented: .constant(true))
        let owner = host(editing, size)
        defer { retire(owner) }
        try await shot(owner,"prompter-empty",folder)
        store.text = sample
        try await shot(owner,"prompter-edit",folder)
        let reading = StudioPrompter(store: store, microphone: microphone, phase: .setup,
            discarding: false, deviceID: nil, presented: .constant(true))
        let panel = host(reading,size)
        defer { retire(panel) }
        for count in [1,2,3] {
            store.lineCount = count
            try await shot(panel,"prompter-\(count)",folder)
        }
        store.text = sample + sample + sample
        memo.toggle(relativeTo: owner)
        try await Task.sleep(for: .milliseconds(330))
        guard let note = NSApplication.shared.windows.first(where: {
            $0.isVisible && $0.identifier?.rawValue == "recorder.memo.window"
        }) else { XCTFail("No memo window"); return }
        note.appearance = NSApplication.shared.appearance
        try await shot(note,"memo-filled",folder)
        store.isScrolling = true
        try await shot(note,"memo-scroll",folder)
        store.isScrolling = false
        store.speed = 1.5
        store.opacity = 0.75
        store.fontSize = 30
        try await shot(note,"memo-adjusted",folder)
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
        let allowed = ["DogSC.RecorderPickers.fixture", "cn.laogou.dogsc.device-picker", "recorder.memo.window"]
        guard allowed.contains(window.identifier?.rawValue ?? "") ||
              String(describing: type(of: window)) == "DisplaySelectionPanel" else {
            XCTFail("Unexpected fixture window"); return
        }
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
        let top = NSScreen.screens.first?.frame.maxY ?? 0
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
            "display":[NSScreen.screens.first?.frame.width ?? 0,top],
            "coordinates":"screen and control bounds top-left, in points",
            "renderer":"AppKit NSView.cacheDisplay"
        ]
        let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted,.sortedKeys])
        try json.write(to:folder.appendingPathComponent(name+".json"),options:.atomic)
    }
}
