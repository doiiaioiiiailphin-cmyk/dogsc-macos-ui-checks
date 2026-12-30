// System checkbox calibration. Uses only public SDK controls in an isolated test window.
// No DogSC source, user defaults, image resources, screen capture, or input events.
import AppKit
import SwiftUI

private struct Sample: Codable {
    let family: String
    let dark: Bool
    let checked: Bool
    let pressed: Bool
    let scale: Int
    let png: String
    let active: Bool
    let highlighted: Bool
}

private struct Checkbox: View {
    let dark: Bool
    let checked: Bool
    let small: Bool
    var body: some View {
        let neutral = dark ? 46.0 / 255 : 242.0 / 255
        let tint = dark
            ? Color(.sRGB, red: 136.0 / 255, green: 195.0 / 255, blue: 1)
            : Color(.sRGB, red: 21.0 / 255, green: 95.0 / 255, blue: 197.0 / 255)
        return Toggle(isOn: .constant(checked)) {
            Text("").frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.checkbox)
        .controlSize(small ? .small : .regular)
        .tint(tint)
        .font(.system(size: 13))
        .frame(width: 26, height: 31)
        .frame(width: 32, height: 32)
        .background(Color(.sRGB, red: neutral, green: neutral, blue: neutral))
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

@main
@MainActor
private struct Probe {
    static func button(in view: NSView) -> NSButton? {
        if let control = view as? NSButton { return control }
        for child in view.subviews {
            if let control = button(in: child) { return control }
        }
        return nil
    }

    static func png(_ view: NSView, scale: Int, to url: URL) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32 * scale,
            pixelsHigh: 32 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .withoutOverwriting)
    }

    static func main() {
        guard let folder = CommandLine.arguments.last, folder.hasPrefix("/") else { return }
        let out = URL(fileURLWithPath: folder, isDirectory: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            do { try await capture(out) } catch { print("Failed to capture isolated checkbox") }
            NSApp.terminate(nil)
        }
        NSApp.run()
    }

    static func capture(_ out: URL) async throws {
        let frame = NSRect(x: 0, y: 0, width: 32, height: 32)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.isRestorable = false
        window.animationBehavior = .none
        window.colorSpace = .sRGB
        // This executable runs on the isolated macOS test machine. A background
        // process draws a gray inactive control even when the checked state is on.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 650_000_000)
        window.makeKey()
        var samples = [Sample]()
        for dark in [false, true] {
            let scheme = dark ? "dark" : "light"
            let gray = CGFloat(dark ? 46 : 242) / 255
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.backgroundColor = NSColor(srgbRed: gray, green: gray, blue: gray, alpha: 1)
            for checked in [false, true] {
                for family in ["swiftui", "swiftui-small", "appkit", "appkit-small",
                               "appkit-tint", "appkit-tint-small"] {
                    let view: NSView
                    let small = family.hasSuffix("small")
                    if family.hasPrefix("swiftui") {
                        view = NSHostingView(rootView: Checkbox(dark: dark, checked: checked, small: small))
                    } else {
                        view = NSView(frame: frame)
                        view.wantsLayer = true
                        view.layer?.backgroundColor = window.backgroundColor.cgColor
                        let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
                        box.font = .systemFont(ofSize: 13)
                        box.controlSize = small ? .small : .regular
                        if family.contains("tint") {
                            box.contentTintColor = dark
                                ? NSColor(srgbRed: 136/255, green: 195/255, blue: 1, alpha: 1)
                                : NSColor(srgbRed: 21/255, green: 95/255, blue: 197/255, alpha: 1)
                        }
                        box.focusRingType = .none
                        box.state = checked ? .on : .off
                        box.sizeToFit()
                        box.setFrameOrigin(NSPoint(x: 3, y: floor((32 - box.frame.height) / 2)))
                        view.addSubview(box)
                    }
                    view.frame = frame
                    window.contentView = view
                    window.setContentSize(frame.size)
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(nil)
                    view.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    try await Task.sleep(nanoseconds: 250_000_000)
                    // NSButton and NSCell are public SDK objects. Some OS versions render the
                    // SwiftUI Toggle without an NSButton. In that case only sample its idle state.
                    let control = button(in: view)
                    for pressed in [false, true] {
                        if pressed && control == nil { continue }
                        if let control {
                            control.cell?.isHighlighted = pressed
                            control.needsDisplay = true
                        }
                        view.needsDisplay = true
                        window.displayIfNeeded()
                        for scale in [1, 2] {
                            let stem = "\(family)-\(scheme)-\(checked ? "on" : "off")-\(pressed ? "down" : "up")"
                            let name = "\(stem)@\(scale)x.png"
                            try png(view, scale: scale, to: out.appendingPathComponent(name))
                            samples.append(Sample(family: family, dark: dark, checked: checked,
                                pressed: pressed, scale: scale, png: name, active: window.isKeyWindow,
                                highlighted: control?.cell?.isHighlighted ?? false))
                        }
                    }
                }
            }
        }
        window.close()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(samples).write(to: out.appendingPathComponent("checkbox.json"),
                                          options: .withoutOverwriting)
        print("Checkbox samples: \(samples.count)")
    }
}

