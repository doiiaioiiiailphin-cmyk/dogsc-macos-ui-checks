// Render blank small controls using public SDKs in this temporary window.
// No input events, project files, external windows, or preference changes.
import AppKit
import SwiftUI

@MainActor private final class Measurement {
    var size = CGSize.zero
    var time = CGSize.zero
    var digits = CGSize.zero
}

private struct SmallButton: View {
    let width: CGFloat
    let textLabel: Bool
    let dark: Bool
    let enabled: Bool
    let sample: Measurement

    var body: some View {
        Button {} label: {
            if textLabel {
                Text(verbatim: "还原所选").hidden()
            } else {
                Color.clear.frame(width: width, height: 12)
            }
        }
        .controlSize(.small)
        .disabled(!enabled)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { sample.size = $0 }
        .frame(width: 200, height: 48)
        .overlay {
            Text(verbatim: "00:00.00    3.0s")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .fixedSize()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { sample.time = $0 }
                .hidden()
            Text(verbatim: "0000000000000000")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .fixedSize()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { sample.digits = $0 }
                .hidden()
        }
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

@main @MainActor private struct SmallButtonViews {
    private static func button(in view: NSView) -> NSButton? {
        if let result = view as? NSButton { return result }
        for child in view.subviews {
            if let result = button(in: child) { return result }
        }
        return nil
    }

    private static func png(_ view: NSView, _ scale: Int, _ file: URL) throws {
        let rect = view.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width) * scale,
                pixelsHigh: Int(rect.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0) else { throw CocoaError(.fileWriteUnknown) }
        rep.size = rect.size
        view.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: file, options: .withoutOverwriting)
    }

    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        NSApp.finishLaunching()
        let frame = NSRect(x: 0, y: 0, width: 200, height: 48)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isRestorable = false
        window.animationBehavior = .none
        window.colorSpace = .sRGB
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: false)
        defer { window.close() }
        var rows = [[String: Any]]()
        for dark in [false, true] {
            let scheme = dark ? "dark" : "light"
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for enabled in [true, false] {
                // Only the SwiftUI automatic button is a reference for the
                // natural size. NSButton samples use the known 64x18 layout
                // from the official release to compare public bezel artwork.
                for family in ["swiftui", "text", "push", "roundRect", "regularSquare", "pushCell"] {
                    let sample = Measurement()
                    let view: NSView
                    if family == "swiftui" || family == "text" {
                        view = NSHostingView(rootView: SmallButton(width: 44,
                            textLabel: family == "text", dark: dark, enabled: enabled, sample: sample))
                    } else {
                        view = NSView(frame: frame)
                        let bezel = NSButton(title: "", target: nil, action: nil)
                        bezel.controlSize = .small
                        bezel.bezelStyle = family == "roundRect" ? .roundRect :
                            (family == "regularSquare" ? .regularSquare : .rounded)
                        bezel.isEnabled = enabled
                        bezel.focusRingType = .none
                        let target = NSRect(x: 68, y: 15, width: 64, height: 18)
                        let inset = bezel.alignmentRectInsets
                        bezel.frame = family == "pushCell" ? target :
                            NSRect(x: target.minX - inset.left, y: target.minY - inset.bottom,
                                   width: target.width + inset.left + inset.right,
                                   height: target.height + inset.bottom + inset.top)
                        sample.size = bezel.frame.size
                        view.addSubview(bezel)
                    }
                    view.frame = frame
                    window.contentView = view
                    window.setContentSize(frame.size)
                    window.makeFirstResponder(nil)
                    view.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.14))
                    let control = button(in: view)
                    for pressed in [false, true] {
                        if pressed && (!enabled || control == nil) { continue }
                        if let control {
                            control.cell?.isHighlighted = pressed
                            control.needsDisplay = true
                        }
                        view.needsDisplay = true
                        window.displayIfNeeded()
                        let state = enabled ? (pressed ? "press" : "idle") : "disabled"
                        let stem = "small-\(scheme)-\(family)-\(state)"
                        for scale in [1, 2] {
                            let name = "\(stem)-\(scale)x.png"
                            try png(view, scale, folder.appendingPathComponent(name))
                            rows.append(["file": name, "scale": scale, "state": state, "theme": scheme,
                                "size": [sample.size.width, sample.size.height], "family": family,
                                "monoTime": [sample.time.width, sample.time.height],
                                "monoDigits": [sample.digits.width, sample.digits.height],
                                "active": window.isKeyWindow, "highlighted": control?.cell?.isHighlighted ?? false])
                        }
                    }
                }
            }
        }
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted])
        try data.write(to: folder.appendingPathComponent("buttons.json"), options: .withoutOverwriting)
        print("Small button samples: \(rows.count)")
    }
}

