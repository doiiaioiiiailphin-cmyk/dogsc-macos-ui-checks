// A self-contained synthetic recording for the unmodified DogSC v0.4.3 editor.
// No UI, desktop, input devices, user media or network services are involved.
import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo
import ImageIO
import RecorderCore

private struct Failure: LocalizedError {
    var errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

@main
private enum Fixture {
    static let pairedScope = ProcessInfo.processInfo.environment["SCENE"] == "editor-scope-pair"
    static let width = 1280, height = 720, fps = 30, seconds = pairedScope ? 18 : 9
    static let cuts: [Int] = pairedScope ? [0, 462, 540] : [0, 54, 153, 216, 270]
    static let movieLength = CMTime(value: CMTimeValue(seconds), timescale: 1)
    static let base = "DogSC Fixture"
    static let videoPath = "media/screen-0001.mp4"
    static let pointerPath = "events/pointer.jsonl"

    static func main() async throws {
        guard CommandLine.arguments.count == 3 else { throw Failure("Expected icon and output directory") }
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let package = output.appendingPathComponent(base + ".dogscproject", isDirectory: true)
        let original = output.appendingPathComponent(base + ".mp4")
        let picture = output.appendingPathComponent("picture.mov")
        let audio = output.appendingPathComponent("calibration.wav")
        let fm = FileManager.default
        for directory in ["media", "events", "assets", "recovery"] {
            try fm.createDirectory(at: package.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        guard let decoder = CGImageSourceCreateWithURL(input as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(decoder, 0, nil) else {
            throw Failure("The original app icon could not be decoded")
        }
        try await makePicture(image, at: picture)
        try writeCalibration(to: audio)
        try await join(picture, audio, at: original)
        let clip = package.appendingPathComponent(videoPath)
        try fm.copyItem(at: original, to: clip)
        try await checkMovie(clip)
        var stickers: [StickerClip] = []
        if ProcessInfo.processInfo.environment["DOGSC_STICKER_FIXTURE"] == "1" {
            // The immutable icon comes from the same runner's stock checkout,
            // also used to build the synthetic main track above.
            let path = "assets/fixture.png"
            try fm.copyItem(at: input, to: package.appendingPathComponent(path))
            stickers = [StickerClip(timing: OverlayTiming(startTime: 0, duration: 3),
                                    relativePath: path, borderWidth: 4)]
        }
        var animations: [AnimationClip] = []
        if ProcessInfo.processInfo.environment["DOGSC_MOTION_FIXTURE"] == "1" {
            // Static local test content for the stock HTML inspector. No animation
            // code, executable scripts or external URLs. Only the bundled icon,
            // a text node and JSON parameters consumed by DogSC itself.
            let icon = try Data(contentsOf: input).base64EncodedString()
            let path = "assets/fixture-motion.dmhtml"
            let document = """
            <!doctype html>
            <html><head>
            <meta charset="utf-8">
            <meta name="dogsc-duration" content="3">
            <script type="application/json" id="dogsc-params">
            {"caption":"DogSC Fixture","ink":"#1462A8","value":42}
            </script>
            </head><body style="margin:0;background:transparent">
            <span id="sample" data-name="Fixture Text" data-param="caption"
                style="position:absolute;left:40%;top:42%;font:500 6vw/1.3 sans-serif;color:var(--ink,#1462A8)">DogSC Fixture</span>
            <img id="icon" data-name="Fixture Icon" width="160" height="160" alt=""
                style="position:absolute;left:14%;top:32%;width:20vw;height:20vw"
                src="data:image/png;base64,\(icon)">
            </body></html>
            """
            try document.write(to: package.appendingPathComponent(path), atomically: true, encoding: .utf8)
            animations = [AnimationClip(timing: OverlayTiming(startTime: 0, duration: 3),
                                        sourcePath: path, width: 1)]
        }
        try writeProject(package, output, stickers: stickers, animations: animations)
    }

    // The only picture content is the supplied AppIconMaster.png on a solid field.
    static func makePicture(_ image: CGImage, at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000,
                                              AVVideoMaxKeyFrameIntervalKey: fps,
                                              AVVideoAllowFrameReorderingKey: false] as [String: Any]
        ])
        input.expectsMediaDataInRealTime = false
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw Failure("H.264 writer unavailable") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure("Cannot start H.264 writer") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adapter.pixelBufferPool else { throw Failure("Pixel buffer pool unavailable") }
        let deadline = Date().addingTimeInterval(90)
        for frame in 0..<(fps * seconds) {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, Date() < deadline else {
                    throw writer.error ?? Failure("H.264 writer stalled")
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            try autoreleasepool {
                var optional: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &optional) == kCVReturnSuccess,
                      let buffer = optional else { throw Failure("Cannot allocate video frame") }
                try paintOriginal(image, into: buffer, frame: frame)
                let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
                guard adapter.append(buffer, withPresentationTime: pts) else {
                    throw writer.error ?? Failure("Cannot encode video frame")
                }
            }
        }
        writer.endSession(atSourceTime: movieLength)
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure("Cannot finish video") }
    }

    static func paintOriginal(_ image: CGImage, into frameBuffer: CVPixelBuffer, frame: Int) throws {
        guard CVPixelBufferLockBaseAddress(frameBuffer, []) == kCVReturnSuccess else {
            throw Failure("Cannot lock frame")
        }
        defer { CVPixelBufferUnlockBaseAddress(frameBuffer, []) }
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(frameBuffer), width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(frameBuffer),
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags) else {
            throw Failure("Cannot create memory bitmap")
        }
        let index = cuts.lastIndex(where: { $0 <= frame }) ?? 0
        let shade: [CGFloat] = [0.88, 0.74, 0.94, 0.80]
        let offset: [CGFloat] = [-150, 0, 150, 0]
        let s = shade[index]
        ctx.setFillColor(red: s * 0.88, green: s * 0.95, blue: s, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        let edge: CGFloat = [340, 388, 436, 472][index]
        let x = CGFloat(width) / 2 + offset[index] - edge / 2
        ctx.draw(image, in: CGRect(x: x, y: CGFloat(height) / 2 - edge / 2, width: edge, height: edge))
    }

    // Quiet, deterministic broadband calibration noise with silent gaps. No music or speech.
    static func writeCalibration(to url: URL) throws {
        let sampleRate = 48_000
        let count = AVAudioFrameCount(sampleRate * seconds)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let samples = buffer.floatChannelData?[0] else { throw Failure("Cannot allocate audio samples") }
        buffer.frameLength = count
        var state: UInt32 = 735
        for i in 0..<Int(count) {
            state = state &* 1_664_525 &+ 1_013_904_223
            let t = Double(i) / Double(sampleRate)
            let active = (0.15...1.8).contains(t) || (2.6...4.35).contains(t) || (5.45...8.65).contains(t)
            samples[i] = active ? (Float(state >> 8) / 8_388_608.0 - 1.0) * 0.026 : 0
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        try file.write(from: buffer)
    }

    static func join(_ picture: URL, _ audio: URL, at url: URL) async throws {
        let composition = AVMutableComposition()
        for (kind, source) in [(AVMediaType.video, picture), (AVMediaType.audio, audio)] {
            let asset = AVURLAsset(url: source)
            guard let original = try await asset.loadTracks(withMediaType: kind).first,
                  let target = composition.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw Failure("Missing source " + kind.rawValue) }
            try target.insertTimeRange(CMTimeRange(start: .zero, duration: movieLength), of: original, at: .zero)
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality),
              export.supportedFileTypes.contains(.mp4) else { throw Failure("MP4 export unavailable") }
        export.outputURL = url
        export.outputFileType = .mp4
        export.timeRange = CMTimeRange(start: .zero, duration: movieLength)
        await withCheckedContinuation { (completion: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { completion.resume() }
        }
        guard export.status == .completed else { throw export.error ?? Failure("MP4 export failed") }
    }

    static func checkMovie(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let videos = try await asset.loadTracks(withMediaType: .video)
        let sound = try await asset.loadTracks(withMediaType: .audio)
        guard abs(duration - Double(seconds)) <= 0.04, videos.count == 1, sound.count == 1,
              let track = videos.first else { throw Failure("Unexpected duration or missing audio/video track") }
        let size = try await track.load(.naturalSize)
        let rate = try await track.load(.nominalFrameRate)
        guard size == CGSize(width: width, height: height), abs(rate - Float(fps)) < 0.1 else {
            throw Failure("Unexpected frame size or rate")
        }
        print("AVFoundation verified \(duration)s, \(size), \(rate)fps, one video and one audio track.")
    }

    static func writeProject(_ package: URL, _ output: URL, stickers: [StickerClip],
                             animations: [AnimationClip]) throws {
        let eventsURL = package.appendingPathComponent(pointerPath)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Fixed RecorderCore enum cases only. No event monitors or input devices.
        let fixtureKeys = ProcessInfo.processInfo.environment["DOGSC_KEYS_FIXTURE"] == "1"
        let activities: [Int:KeyboardActivity] = fixtureKeys
            ? [30:.typing,45:.typing,54:.typing,150:.copy,246:.typing,267:.typing,396:.undo,486:.save] : [:]
        var pointerData = Data()
        for frame in 0..<(seconds * 60) {
            let t = Double(frame) / 60
            let phase = 2 * Double.pi * t / Double(seconds)
            let point = NormalizedPoint(x: 0.50 - 0.26 * cos(phase), y: 0.48 + 0.13 * sin(phase * 2))
            let kind: PointerEventKind = (frame == 78 || frame == 337) ? .leftClick : .move
            let record = PointerEventRecord(time: t, location: point, kind: kind, keyboardActivity: activities[frame])
            pointerData.append(try encoder.encode(record))
            pointerData.append(10)
        }
        try pointerData.write(to: eventsURL, options: .atomic)
        let lines = try Data(contentsOf: eventsURL).split(separator: 10)
        guard lines.count == seconds * 60 else { throw Failure("Unexpected pointer count") }
        for line in lines { _ = try decoder.decode(PointerEventRecord.self, from: Data(line)) }

        let segments = zip(cuts, cuts.dropFirst()).map { a, b in
            RecordingSegment(sourceStart: Double(a) / Double(fps), sourceDuration: Double(b - a) / Double(fps))
        }
        let captions = [
            SubtitleCue(timing: OverlayTiming(startTime: 0.05, duration: 1.67),
                        text: "这是第一段画面", secondaryText: "This is the first shot."),
            SubtitleCue(timing: OverlayTiming(startTime: 1.82, duration: 2.50),
                        text: "指针向右移动", secondaryText: "The pointer moves to the right.")
        ]
        // Camera inspector fixtures use the exact same generated frames.
        // No cameras, capture sessions, mic or remote media are involved.
        var camera: ProjectMediaReference?
        if ProcessInfo.processInfo.environment["DOGSC_CAMERA_FIXTURE"] == "1" {
            let path = "media/camera-0001.mp4"
            try FileManager.default.copyItem(at: package.appendingPathComponent(videoPath),
                                             to: package.appendingPathComponent(path))
            camera = ProjectMediaReference(relativePath: path)
        }
        var videos: [VideoClip] = []
        if ProcessInfo.processInfo.environment["DOGSC_VIDEO_FIXTURE"] == "1" {
            let path = "assets/fixture-video.mp4"
            try FileManager.default.copyItem(at: package.appendingPathComponent(videoPath),
                                             to: package.appendingPathComponent(path))
            var small = VideoClip(timing: OverlayTiming(startTime: 0, duration: 4.5),
                                  sourcePath: path, sourceStart: 1,
                                  position: NormalizedPoint(x: 0.78, y: 0.76), width: 0.32)
            small.sourceFileEnd = Double(seconds)
            var framed = VideoClip(timing: OverlayTiming(startTime: 4.75, duration: 3.5),
                                   sourcePath: path, sourceStart: 0.25,
                                   position: NormalizedPoint(x: 0.55, y: 0.44), width: 0.64)
            framed.sourceFileEnd = Double(seconds)
            framed.maskShape = .rounded
            framed.contentScale = 1.35
            framed.cameraMode = .videoInFront
            videos = [small, framed]
        }
        var project = RecorderProject(
            title: base, capture: CaptureConfiguration(source: .display, captureFrameRate: .fps30, captureCodec: .h264,
                                                      recordsSystemAudio: true, recordsMicrophone: false, recordsCamera: camera != nil),
            timeline: ProjectTimeline(sourceSequence: .edited(segments), stickerClips: stickers,
                                      animationClips: animations, videoClips: videos, subtitleCues: captions,
                                      subtitleStyle: SubtitleStyle(showsSecondary: true)),
            media: ProjectMediaManifest(screen: ProjectMediaReference(relativePath: videoPath),
                                        camera: camera,
                                        pointerEvents: ProjectMediaReference(relativePath: pointerPath))
        )
        if pairedScope {
            var paired = segments
            var style = SegmentSceneStyle(project: project)
            style.canvas.padding = 100
            style.canvas.cornerRadius = 0
            style.canvas.screenFrame = .browserLight
            paired[0].sceneStyle = style
            project.timeline.sourceSequence = .edited(paired)
        }
        if fixtureKeys { project.timeline.showsKeyboardHints = true }
        if ProcessInfo.processInfo.environment["DOGSC_LEGACY_FIXTURE"] == "1" {
            project.openingSequence = OpeningSequence(isEnabled: true, preset: .light3D, duration: 1.5)
        }
        try ProjectValidator.validate(project)
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let projectURL = package.appendingPathComponent("project.json")
        try encoder.encode(project).write(to: projectURL, options: .atomic)
        decoder.dateDecodingStrategy = .iso8601
        let copy = try decoder.decode(RecorderProject.self, from: Data(contentsOf: projectURL))
        try ProjectValidator.validate(copy)
        guard copy.version == 28, case let .edited(seq) = copy.timeline.sourceSequence,
              seq.count == cuts.count - 1, copy.timeline.subtitleCues == captions, copy.timeline.stickerClips == stickers,
              copy.timeline.animationClips == animations, copy.timeline.videoClips == videos, copy.media?.camera == camera,
              copy.media?.screen.relativePath == videoPath, copy.media?.pointerEvents?.relativePath == pointerPath
        else { throw Failure("Native RecorderCore round trip failed") }
        let srt = """
        1
        00:00:00,050 --> 00:00:01,720
        这是第一段画面
        This is the first shot.

        2
        00:00:01,820 --> 00:00:04,320
        指针向右移动
        The pointer moves to the right.

        """
        try srt.write(to: output.appendingPathComponent(base + ".srt"), atomically: true, encoding: .utf8)
        print("RecorderCore verified schema \(copy.version), \(seq.count) segments, \(captions.count) bilingual cues, \(lines.count) pointer events.")
    }
}

