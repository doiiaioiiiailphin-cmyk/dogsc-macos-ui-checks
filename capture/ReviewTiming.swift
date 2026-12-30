// AppKit timing check for RecordingCompletionWindow.swift:211-274.
// xcrun swiftc -swift-version 5 capture/ReviewTiming.swift -o review-timing
// review-timing path/to/output.json
// Only synthetic, non-interactive panels belonging to this process.
import AppKit
import QuartzCore

private func points(_ fn: CAMediaTimingFunction?) -> [[Float]]? {
    guard let fn else { return nil }
    return (0..<4).map { index in
        var values = [Float](repeating: 0, count: 2)
        values.withUnsafeMutableBufferPointer { ptr in
            fn.getControlPoint(at: index, values: ptr.baseAddress!)
        }
        return values
    }
}

private struct Sample: Encodable {
    let t: Double
    let alpha: CGFloat
    let dx: CGFloat
    let width: CGFloat
    let height: CGFloat
    let layerAlpha: Float?
}

private struct Trial: Encodable {
    let name: String
    let index: Int
    let duration: Double
    let witness: Bool
    let contextPoints: [[Float]]?
    let layerPoints: [[Float]]?
    let samples: [Sample]
}

private struct Report: Encodable {
    let reduceMotion: Bool
    let trials: [Trial]
}

@MainActor
private func runTrial(_ name: String, _ index: Int, witness: Bool) -> Trial {
    let reduce = name.hasSuffix("Reduced")
    let entering = name.hasPrefix("reviewIn")
    let fit = name == "reviewFit"
    let opening = name == "reviewOpen"
    let duration = fit ? 0.22 : (entering ? (reduce ? 0.14 : 0.22) : (reduce ? 0.08 : 0.15))
    let base = NSRect(x: 80, y: 80, width: 358, height: 328)
    let start = (entering && !reduce) ? base.offsetBy(dx: 12, dy: 0) : base
    let panel = NSPanel(contentRect: start, styleMask: [.borderless], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.animationBehavior = .none
    panel.isReleasedWhenClosed = false
    panel.isMovableByWindowBackground = true
    panel.hidesOnDeactivate = false
    panel.isFloatingPanel = true
    panel.becomesKeyOnlyIfNeeded = false
    panel.level = .floating
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    defer {
        panel.orderOut(nil)
        panel.close()
    }

    // Alternate untouched window-only runs with a layer-backed view that
    // witnesses the group's resolved CA timing function, if one is installed.
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.white.cgColor
    view.alphaValue = witness && entering ? 0 : 1
    panel.contentView?.addSubview(view)
    panel.alphaValue = entering ? 0 : 1
    panel.orderFrontRegardless()
    panel.displayIfNeeded()
    CATransaction.flush()
    if !entering {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.075))
    }

    var samples = [Sample]()
    var contextPoints: [[Float]]?
    var layerPoints: [[Float]]?
    let zero = CACurrentMediaTime()
    @MainActor func sample() {
        let t = CACurrentMediaTime() - zero
        let frame = panel.frame
        let layer = view.layer
        samples.append(Sample(t: t, alpha: panel.alphaValue, dx: frame.minX-base.minX,
                              width: frame.width, height: frame.height,
                              layerAlpha: witness ? layer?.presentation()?.opacity : nil))
        if witness && layerPoints == nil {
            for key in layer?.animationKeys() ?? [] {
                if let basic = layer?.animation(forKey: key) as? CABasicAnimation,
                   basic.keyPath == "opacity", let data = points(basic.timingFunction) {
                    layerPoints = data
                }
            }
        }
    }
    sample()
    NSAnimationContext.runAnimationGroup { context in
        context.duration = duration
        if fit || (entering && !reduce) {
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.72, 0.18, 1)
        } else if !entering {
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
        }
        // For reviewInReduced leave timingFunction exactly as AppKit created it.
        if fit {
            let strip = NSRect(x: base.maxX-288, y: base.minY, width: 288, height: 48)
            panel.animator().setFrame(strip, display: true)
        } else {
            if !reduce && !opening {
                let frame = entering ? base : base.offsetBy(dx: 10, dy: 0)
                panel.animator().setFrame(frame, display: true)
            }
            panel.animator().alphaValue = entering ? 1 : 0
            if witness {
                view.animator().alphaValue = entering ? 1 : 0
            }
        }
        contextPoints = points(context.timingFunction)
    }
    while CACurrentMediaTime()-zero < duration + 0.125 {
        sample()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.0/480))
    }
    sample()
    return Trial(name: name, index: index, duration: duration, witness: witness,
                 contextPoints: contextPoints, layerPoints: layerPoints, samples: samples)
}

@MainActor
private func capture() throws {
    guard CommandLine.arguments.count == 2 else {
        throw NSError(domain: "review-timing", code: 64)
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    application.finishLaunching()
    var trials = [Trial]()
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    for name in ["reviewInReduced", "reviewIn", "reviewFit", "reviewOpen", "reviewOut", "reviewOutReduced"] {
        let count = name == "reviewInReduced" ? 12 : 4
        for index in 0..<count {
            let trial = runTrial(name, index, witness: (index % 2 == 1 && name != "reviewFit"))
            trials.append(trial)
        }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let bytes = try encoder.encode(Report(reduceMotion: reduced, trials: trials))
    try bytes.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
    print("Measured \(trials.count) synthetic review panel transitions.")
}

try MainActor.assumeIsolated { try capture() }
