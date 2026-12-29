import CoreImage
import CoreImage.CIFilterBuiltins
import RecorderCore
import Foundation

@main
enum OpticsCheck {
    static func main() throws {
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let picture=URL(fileURLWithPath:CommandLine.arguments[2])
        let image=CIImage(contentsOf:picture)!
        let bounds=CGRect(x:0,y:0,width:640,height:360)
        let context=CIContext()
        let field=CIImage(color:CIColor(red:0.31,green:0.57,blue:0.73)).cropped(to:bounds)
        let source=image.transformed(by:CGAffineTransform(scaleX:320/image.extent.width,y:320/image.extent.height))
            .transformed(by:CGAffineTransform(translationX:174,y:17)).composited(over:field)
        func save(_ item:CIImage,_ name:String) throws {
            try context.writePNGRepresentation(of:item.cropped(to:bounds),to:folder.appendingPathComponent(name+".png"),
                format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!)
        }
        try save(source,"source")
        let input=CIImage(contentsOf:folder.appendingPathComponent("source.png"))!
        let encoder=JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let frame=CompositionSize(width:640,height:360)
        let styles:[LensTexture]=[.none,.crt,.vhs,.fisheye,.film,.macro,.prism]
        for index in 0...10 {
            var project=RecorderProject(title:"DogSC",timeline:ProjectTimeline(sourceSequence:.edited([
                RecordingSegment(sourceStart:0,sourceDuration:4)
            ])),media:ProjectMediaManifest(screen:ProjectMediaReference(relativePath:"media/plate.mp4")))
            project.motion.lens.effectScope = .whole
            if index<styles.count {
                project.motion.lens.texture=styles[index]
                project.motion.lens.textureStrength=0.76
            } else if index==7 {
                project.motion.lens.vignetteEnabled=true
            } else if index==8 {
                project.motion.lens.usesDiagonalFocus=true
                project.motion.lens.depth=0.87
            } else if index==9 {
                project.motion.lens.motionBlurEnabled=true
                project.motion.lens.motionBlurStrength=0.78
            } else {
                project.openingSequence=OpeningSequence(isEnabled:true,preset:.focusIn,duration:1.5)
            }
            project.zoomAnimations=[ZoomAnimationClip(startTime:0.05,endTime:2.8,scale:2.4,
                focus:.init(x:0.57,y:0.27),enterDuration:0.85,exitDuration:0.68)]
            if index != 10 {
                let timing=TransitionTiming(startTime:0.22,duration:2.16,leadInDuration:0.5,easing:.cubic,returnDuration:0.59)
                project.timeline.screenMotionClips=[ScreenMotionClip(timing:timing,target:ScreenMotionState(
                    position:.init(x:0.39,y:0.54),scale:1.14,rotationX:-7,rotationY:15,rotationZ:-14))]
            }
            try encoder.encode(project).write(to:folder.appendingPathComponent("scene-\(index).json"))
            for (j,t) in [0.0,0.19,0.38,0.61,1.33,2.68,3.06].enumerated() {
                let scene=FrameSceneEvaluator.scene(project:project,time:t,outputDuration:4,frameRate:60,
                    canvasSize:frame,sourceAspectRatio:16.0/9.0)
                let result=SharedFrameRenderer.lensImage(input,screen:scene.screen,extent:bounds,time:t)
                let composited=SharedFrameRenderer.canvasDepth(result,screen:scene.screen,extent:bounds)
                try save(composited,"sample-\(index)-\(j)")
            }
        }
    }
}
