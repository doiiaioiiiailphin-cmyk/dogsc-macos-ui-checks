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
    var body: some View {
        let neutral = dark ? 46.0 / 255 : 242.0 / 255
        let tint = dark
            ? Color(.sRGB, red: 136.0 / 255, green: 195.0 / 255, blue: 1)
            : Color(.sRGB, red: 21.0 / 255, green: 95.0 / 255, blue: 197.0 / 255)
        return Toggle(isOn: .constant(checked)) {
            Text("").frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.checkbox)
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

    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        NSApp.finishLaunching()
        let frame = NSRect(x: 0, y: 0, width: 32, height: 32)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.isRestorable = false
        window.animationBehavior = .none
        window.colorSpace = .sRGB
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: false)
        var samples = [Sample]()
        for dark in [false, true] {
            let scheme = dark ? "dark" : "light"
            let gray = CGFloat(dark ? 46 : 242) / 255
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.backgroundColor = NSColor(srgbRed: gray, green: gray, blue: gray, alpha: 1)
            for checked in [false, true] {
                for family in ["swiftui", "appkit"] {
                    let view: NSView
                    if family == "swiftui" {
                        view = NSHostingView(rootView: Checkbox(dark: dark, checked: checked))
                    } else {
                        view = NSView(frame: frame)
                        view.wantsLayer = true
                        view.layer?.backgroundColor = window.backgroundColor.cgColor
                        let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
                        box.font = .systemFont(ofSize: 13)
                        box.controlSize = .regular
                        box.focusRingType = .none
                        box.state = checked ? .on : .off
                        box.sizeToFit()
                        box.setFrameOrigin(NSPoint(x: 3, y: floor((32 - box.frame.height) / 2)))
                        view.addSubview(box)
                    }
                    view.frame = frame
                    window.contentView = view
                    window.setContentSize(frame.size)
                    window.makeFirstResponder(nil)
                    view.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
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

