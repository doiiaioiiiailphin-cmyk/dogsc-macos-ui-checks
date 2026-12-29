import Foundation
import RecorderCore

// Pure RecorderCore fixture. Neither video I/O nor capture permission is needed.
struct Take: Encodable {
    let project: RecorderProject
    let points: [[Double]]
    let samples: [[Double]]
}

@main
enum Collect {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let manifest = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "media/plate.mp4"),
            camera: ProjectMediaReference(relativePath: "media/secondary.mp4"),
            pointerEvents: ProjectMediaReference(relativePath: "events/points.jsonl"))
        var input = [PointerEventRecord]()
        var points = [[Double]]()
        for frame in 0..<270 {
            let t = Double(frame) / 60
            let x = 0.435 + 0.25 * cos(1.22 * t)
            let y = 0.56 - 0.315 * sin(2.41 * t)
            let click = frame == 31 || frame == 123
            input.append(PointerEventRecord(time: t, location: .init(x:x,y:y), kind:click ? .leftClick : .move))
            points.append([t,x,y,click ? 1 : 0])
        }
        let durations = [RecordingSource.primaryID: RecordingSourceMedia(manifest:manifest,
            videoRange:MediaTimeRange(start:0,duration:4.5)!, cameraRange:MediaTimeRange(start:0,duration:4.5)!,
            pointerEvents:input)]
        let sequence = SourceSequence.edited([RecordingSegment(sourceStart:0,sourceDuration:4)])
        let plan = try ProjectTimelineMediaPlan(sourceSequence:sequence, sources:durations)
        let encoder=JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let canvas=CompositionSize(width:1280,height:720)
        let camera=CompositionSize(width:640,height:480)
        let styles:[ScreenFrameStyle] = [.none,.windowLight,.windowDark,.browserLight,.browserDark,.devicePhone,
                .deviceTablet,.devicePhonePortrait,.devicePhoneLandscape,.deviceTabletPortrait,.deviceTabletLandscape]
        for i in 0..<styles.count {
            var p=RecorderProject(title:"DogSC QA",capture:CaptureConfiguration(source:.display,
                    captureFrameRate:.fps30,captureCodec:.h264,recordsSystemAudio:false,
                    recordsMicrophone:false,recordsCamera:true),timeline:ProjectTimeline(sourceSequence:sequence),media:manifest)
            p.canvas.screenFrame=styles[i]
            p.canvas.insetOpacity=0.27
            p.canvas.borderWidth=2.5
            p.canvas.contentScale=0.91
            p.canvas.contentPosition=NormalizedPoint(x:0.48,y:0.43)
            p.canvas.screenFrameToolbarScale=1.1
            p.canvas.crop=NormalizedCrop(x:0.08,y:0.07,width:0.84,height:0.88)
            p.motion.lens.motionBlurEnabled=true
            p.motion.lens.usesDiagonalFocus=true
            p.motion.lens.vignetteEnabled=true
            p.motion.lens.texture=LensTexture.allCases[i % LensTexture.allCases.count]
            let openings=OpeningSequencePreset.allCases
            if i<openings.count {
                p.openingSequence=OpeningSequence(isEnabled:true,preset:openings[i],headline:"DogSC",motionCurve:.smooth,
                        duration:1.1,stagger:0.11)
            }
            let ease=ZoomEasingPreset.allCases[i % ZoomEasingPreset.allCases.count]
            let pace=ZoomPaceMode.allCases[i % ZoomPaceMode.allCases.count]
            p.zoomAnimations=[
                ZoomAnimationClip(startTime:0.12,endTime:1.73,scale:1.9,focus:.init(x:0.38,y:0.61),
                        origin:i % 2 == 0 ? .automatic : .manual,paceMode:pace,easing:ease,enterDuration:0.48,exitDuration:0),
                ZoomAnimationClip(startTime:1.73,endTime:3.21,scale:1.41,focus:.init(x:0.75,y:0.39),
                        easing:ease,enterDuration:0.42,exitDuration:0.69)]
            let timing=TransitionTiming(startTime:1.2,duration:1.56,leadInDuration:0.52,easing:ease,returnDuration:0.59)
            let pose=ScreenMotionState(position:.init(x:0.59,y:0.28),scale:1.14,
                        rotationX:12,rotationY:-19,rotationZ:6,perspective:0.71)
            p.timeline.screenMotionClips=[ScreenMotionClip(timing:timing,target:pose,
                        origin:i%2==1 ? .automatic : .manual,dynamicTilt:i%2==1)]
            p.timeline.cameraMotionClips=[CameraMotionClip(timing:timing,target:CameraMotionState(
                        position:.init(x:0.13,y:0.79),size:0.29,roundness:0.35,opacity:0.74))]
            var samples=[[Double]]()
            for tick in 0..<240 {
                let time=Double(tick)/60
                let frame=FrameSceneEvaluator.scene(project:p,time:time,outputDuration:4,frameRate:60,canvasSize:canvas,
                        sourceAspectRatio:16.0/9.0,cameraSourceSize:camera,pointerTrack:plan.pointer,
                        cameraTimeline:plan.camera,recordingSourceID:RecordingSource.primaryID)
                let screen=frame.screen
                var values=[Double]()
                func rect(_ r:CompositionRect) { values += [r.x,r.y,r.width,r.height] }
                rect(screen.baseRect)
                rect(screen.finalRect)
                let q=screen.projectedQuad
                for v in [q.topLeft,q.topRight,q.bottomRight,q.bottomLeft] {values += [v.x,v.y]}
                values += [screen.cornerRadius,screen.borderWidth,screen.borderOpacity,screen.opacity]
                values += [screen.opening?.focus.x ?? 0.5,screen.opening?.focus.y ?? 0.5]
                values += [screen.focusBlur,screen.zoomBlur,screen.motionBlur.x,screen.motionBlur.y]
                values += [screen.vignette,screen.fieldBlur,screen.focusBandAngle ?? 0,screen.textureAmount,screen.scanlineStrength]
                if let c=frame.camera {
                    rect(c.rect)
                    values += [c.sourceFocus.x,c.sourceFocus.y,c.contentScale,c.cornerRadius,c.borderWidth,c.opacity]
                } else {values += [Double](repeating:0,count:10)}
                samples.append(values)
            }
            let result=Take(project:p,points:points,samples:samples)
            let destination=root.appendingPathComponent("scene-\(i).json")
            try encoder.encode(result).write(to:destination,options:.withoutOverwriting)
            print(i,styles[i],samples.count,samples.first?.count ?? 0)
        }
    }
}
