// Independent macOS probe. lessons.sh supplies the original SwiftUI code
// and the original animation expression to the same compilation unit.
private final class LessonSamples: @unchecked Sendable {
    static let shared = LessonSamples()
    private let lock = NSLock()
    private var values = [Double]()

    var snapshot: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }

    func sample<V: VectorArithmetic>(_ delta: V, animation: Animation, context: AnimationContext<V>) {
        lock.lock()
        defer { lock.unlock() }
        let d = delta.magnitudeSquared
        guard values.isEmpty && d > 0 else { return }
        var test = context
        let count = Int((lessonDuration * Double(lessonRate)).rounded())
        for frame in 0...count {
            let time = Double(frame) / Double(lessonRate)
            guard let value = animation.animate(value: delta, time: time, context: &test) else {
                // SwiftUI removes an animation on completion. Use the
                // original assignment in EditorLesson.body for this frame.
                if frame == count { values.append(lessonDestination) }
                break
            }
            let error = (delta - value).magnitudeSquared
            values.append((d + value.magnitudeSquared - error) / (2 * d))
        }
    }
}

private struct LessonClock: CustomAnimation {
    let upstream: Animation
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        LessonSamples.shared.sample(value, animation: upstream, context: context)
        return upstream.animate(value: value, time: time, context: &context)
    }
}

@MainActor private final class LessonTrigger: ObservableObject {
    @Published var t = 0.0
}

private struct LessonHost: View {
    @ObservedObject var trigger: LessonTrigger
    var body: some View {
        lessonView(step: .library, t: trigger.t, reduceMotion: false)
            .frame(width: lessonWidth, height: lessonHeight)
            .animation(Animation(LessonClock(upstream: originalAnimation())), value: trigger.t)
    }
}

@main @MainActor private struct LessonProbe {
    static func clock() throws -> [Double] {
        let trigger = LessonTrigger()
        let host = NSHostingController(rootView: LessonHost(trigger: trigger))
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: lessonWidth, height: lessonHeight),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentViewController = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        host.view.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: lessonDelay))
        trigger.t = lessonDestination
        host.view.layoutSubtreeIfNeeded()
        let limit = Date(timeIntervalSinceNow: lessonDuration + 1)
        while LessonSamples.shared.snapshot.isEmpty && Date() < limit {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        let values = LessonSamples.shared.snapshot
        guard values.count == Int((lessonDuration * Double(lessonRate)).rounded()) + 1,
              abs(values[0]) < 0.000001,
              abs(values.last! - lessonDestination) < 0.000001 else {
            print("Incomplete SwiftUI animation context:", values.count, "samples")
            throw CocoaError(.coderInvalidValue)
        }
        return values
    }

    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let values = try clock()
        try JSONEncoder().encode(values).write(to: directory.appendingPathComponent("clock.json"))
        let lessons: [EditorLesson.Example] = [.library, .monitor, .inspector, .timeline, .trim, .deliver]
        for (mode, label, appearance) in [(ColorScheme.light, "light", NSAppearance.Name.aqua),
                                          (.dark, "dark", NSAppearance.Name.darkAqua)] {
            app.appearance = NSAppearance(named: appearance)
            for step in lessons {
                for factor in [1, 2] {
                    let stem = "\(step).\(label).\(factor)x"
                    let folder = directory.appendingPathComponent(stem, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                    for i in 0...values.count {
                        try autoreleasepool {
                            let reduced = i == values.count
                            let sample = lessonView(step: step, t: reduced ? 0 : values[i], reduceMotion: reduced)
                                .frame(width: lessonWidth, height: lessonHeight)
                                .environment(\.colorScheme, mode)
                            let renderer = ImageRenderer(content: sample)
                            renderer.scale = CGFloat(factor)
                            guard let image = renderer.cgImage,
                                  image.width == Int(lessonWidth) * factor,
                                  image.height == Int(lessonHeight) * factor,
                                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                            else { throw CocoaError(.fileWriteUnknown) }
                            let name = reduced ? "reduced" : String(i)
                            try png.write(to: folder.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
                        }
                    }
                    print("Rendered", stem, values.count, "frames + reduceMotion")
                }
            }
        }
    }
}
