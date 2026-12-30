// Isolated XCTest fixture only. Clicks go directly to this synthetic NSPanel.
// Only the temporary GitHub-hosted Mac may move the pointer over this same
// panel, after both process and topmost-window checks. No desktop capture.
import AppKit
import SwiftUI
import XCTest
@testable import DogSCApp

private enum Plate: String, CaseIterable {
    case quiet, quietTile, primary, primaryLarge, ghost, toolbar, toolbarWide
    case dismiss, destructive, destructiveIcon
    case slider, sliderStart, sliderEnd, readout, activeReadout
}

@MainActor private final class Observations {
    var entered = false
    var activated = false
    var dragging = false
}

@MainActor private final class TestPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    static var hostedTest: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["GITHUB_ACTIONS"] == "true" && env["RUNNER_OS"] == "macOS" &&
            env["RUNNER_ENVIRONMENT"] == "github-hosted" && env["DOGSC_UI_OUT"] != nil
    }

    func moveInside(_ point: NSPoint) {
        guard Self.hostedTest, isVisible, isKeyWindow, NSApp.isActive,
              NSApp.window(withWindowNumber: windowNumber) === self,
              let screen = NSScreen.screens.first else { return }
        let destination = convertPoint(toScreen: point)
        guard frame.insetBy(dx: 1, dy: 1).contains(destination), screen.frame.contains(destination),
              NSWindow.windowNumber(at: destination, belowWindowWithWindowNumber: 0) == windowNumber else { return }
        let position = CGPoint(x: destination.x, y: screen.frame.maxY - destination.y)
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: position, mouseButton: .left) else { return }
        event.post(tap: .cghidEventTap)
    }
}

@MainActor private struct OriginalControl: View {
    let specimen: Plate
    let observed: Observations
    @State private var position: Double = 0.5

    private func blank(_ width: CGFloat, _ height: CGFloat = 16) -> some View {
        Button { observed.activated = true } label: {
            Color.clear.frame(width: width, height: height)
        }
    }

    @ViewBuilder var body: some View {
        switch specimen {
        case .quiet, .quietTile:
            blank(76)
                .buttonStyle(EditorQuietButtonStyle())
                .environment(\.editorInsideTile, specimen == .quietTile)
        case .primary:
            blank(70).buttonStyle(EditorPrimaryButtonStyle())
        case .primaryLarge:
            blank(70).buttonStyle(EditorPrimaryButtonStyle(minHeight: 36))
        case .ghost:
            blank(76).buttonStyle(EditorGhostButtonStyle())
        case .toolbar:
            blank(28,28).buttonStyle(EditorToolbarPressButtonStyle())
        case .toolbarWide:
            blank(152,26).buttonStyle(EditorToolbarPressButtonStyle())
        case .dismiss:
            blank(12).buttonStyle(EditorDismissIconButtonStyle())
        case .destructive:
            blank(53).buttonStyle(EditorDestructiveButtonStyle()).frame(width: 96)
        case .destructiveIcon:
            blank(12).buttonStyle(EditorDestructiveIconButtonStyle())
        case .slider, .sliderStart, .sliderEnd:
            EditorSlider(value: specimen == .slider ? $position : .constant(specimen == .sliderStart ? 0 : 1),
                         range: 0...1, resetValue: 0.5,
                         onEditingChanged: { if $0 { observed.dragging = true } })
                .frame(width: 180)
        case .readout, .activeReadout:
            EditorInspectorParameterReadout(title: "", valueText: "", isEditing: specimen == .activeReadout,
                editConfiguration: EditorInspectorParameterEditConfiguration(draftText: "",
                    onBegin: { observed.activated = true }, onPreview: { _ in true }, onCommit: {}, onCancel: {}),
                showsTitle: false, isEmbedded: false)
                .frame(width: 44, height: 26)
        }
    }
}

final class ButtonViews: XCTestCase {
    @MainActor private func record(_ specimen: Plate, _ dark: Bool, _ enabled: Bool,
                                    _ folder: URL) async throws -> [String:Any] {
        let observed = Observations()
        let name = specimen.rawValue + (dark ? "-dark" : "-light")
        let view = OriginalControl(specimen: specimen, observed: observed)
            .disabled(!enabled)
            .onHover { if $0 { observed.entered = true } }
            .frame(width: 200, height: 48)
            .environment(\.colorScheme, dark ? .dark : .light)
        let controller = NSHostingController(rootView: view)
        let panel = TestPanel(contentRect: CGRect(x: 18,y: 112,width: 200,height: 48),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.contentViewController = controller
        // Begin outside the pointer so no previous hover leaks into idle.
        if panel.frame.contains(NSEvent.mouseLocation) {
            panel.setFrameOrigin(NSPoint(x: 260, y: 112))
        }
        if TestPanel.hostedTest {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(nil)
        } else {
            panel.orderFrontRegardless()
        }
        defer { panel.orderOut(nil); panel.close() }
        controller.view.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(65))

        let area = controller.view.bounds
        let center = controller.view.convert(CGPoint(x: area.midX,y: area.midY), to: nil)
        let corner = controller.view.convert(CGPoint(x: 2,y: 2), to: nil)
        let start = ProcessInfo.processInfo.systemUptime
        var times: [String:Double] = [:]
        @MainActor func move(_ type: NSEvent.EventType, _ point: NSPoint, _ id: Int) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: id, clickCount: type == .mouseMoved ? 0 : 1, pressure: 1))
            panel.sendEvent(event)
        }
        @MainActor func save(_ state: String) throws {
            controller.view.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            times[state] = ProcessInfo.processInfo.systemUptime - start
            for scale in [1,2] {
                let buffer = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,
                    pixelsWide:Int(area.width)*scale,pixelsHigh:Int(area.height)*scale,
                    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                    colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
                buffer.size = area.size
                controller.view.cacheDisplay(in: area, to: buffer)
                let png = try XCTUnwrap(buffer.representation(using: .png, properties: [:]))
                let file = folder.appendingPathComponent("\(name)-\(state)-\(scale)x.png")
                try png.write(to: file, options: .withoutOverwriting)
            }
        }
        if enabled {
            try move(.mouseMoved, corner, 1)
            try await Task.sleep(for: .milliseconds(135))
            try save("idle")
            // The local NSEvents are sufficient for presses; actual tracking
            // area entry also needs a WindowServer pointer update.
            panel.moveInside(corner)
            try await Task.sleep(for: .milliseconds(80))
            panel.moveInside(center)
            try move(.mouseMoved, center, 2)
            try await Task.sleep(for: .milliseconds(245))
            try save("hover-requested")
            try move(.leftMouseDown, center, 3)
            try await Task.sleep(for: .milliseconds(250))
            try save("press-requested")
            try move(.leftMouseUp, center, 4)
            try await Task.sleep(for: .milliseconds(55))
            if specimen == .readout || specimen == .activeReadout {
                try await Task.sleep(for: .milliseconds(320))
                try save("editing-requested")
            }
        } else {
            try save("disabled")
        }
        // Requested states must be compared with the corresponding idle image
        // and these observations before they may be treated as captured states.
        return ["control":name,"enabled":enabled,"width":area.width,"height":area.height,
                "timestamps":times,"observedHover":observed.entered,"observedAction":observed.activated,
                "observedSliderDrag":observed.dragging]
    }

    @MainActor func testOriginalButtonAndParameterSurfaces() async throws {
        let out = try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"])
        let folder = URL(fileURLWithPath: out, isDirectory:true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories:true)
        let app = NSApplication.shared
        let old = app.appearance
        defer { app.appearance = old }
        var rows = [[String:Any]]()
        for dark in [false,true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for specimen in Plate.allCases {
                for enabled in [true,false] {
                    let row = try await record(specimen, dark, enabled, folder)
                    rows.append(row)
                }
            }
        }
        let bytes = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted,.sortedKeys])
        try bytes.write(to: folder.appendingPathComponent("observations.json"), options:.withoutOverwriting)
    }
}
