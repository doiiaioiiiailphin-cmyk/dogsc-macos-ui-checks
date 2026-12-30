// Independent renderer captures using deterministic CIImage sources only.
import CoreImage
import RecorderCore
import XCTest
@testable import DogSCApp

final class OutputViews: XCTestCase {
    @MainActor func testOriginalComposite() throws {
        let root=try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"])
        let folder=URL(fileURLWithPath:root,isDirectory:true)
        let ctx=CIContext()
        let space=try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        func save(_ plane:CIImage,_ key:String,_ rect:CGRect) throws {
            try ctx.writePNGRepresentation(of:plane.cropped(to:rect), to:folder.appendingPathComponent(key+".png"),
                                            format:.RGBA8,colorSpace:space)
        }
        let manifest=ProjectMediaManifest(screen:ProjectMediaReference(relativePath:"media/plate.mp4"))
        let seq=SourceSequence.edited([RecordingSegment(sourceStart:0,sourceDuration:4)])
        let source=RecordingSourceMedia(manifest:manifest,videoRange:MediaTimeRange(start:0,duration:4)!)
        let plan=try ProjectTimelineMediaPlan(sourceSequence:seq,sources:[RecordingSource.primaryID:source])
        let styles:[ScreenFrameStyle]=[.none,.windowLight,.windowDark,.browserLight,.browserDark,.devicePhone,
            .deviceTablet,.devicePhonePortrait,.devicePhoneLandscape,.deviceTabletPortrait,.deviceTabletLandscape]
        func colour(_ hex:UInt32) -> CIColor {
            let c=HexColor(rgb24:hex).components
            return CIColor(red:c.red,green:c.green,blue:c.blue)
        }
        var table=[[String:Any]]()
        for (index,style) in styles.enumerated() {
            let portrait=[7,9].contains(index)
            let sw=[5,8].contains(index) ? 780 : (index==7 ? 360 : (index==9 ? 480 : 640))
            let sh=index==7 ? 780 : (index==9 ? 640 : (index==6 || index==10 ? 480 : 360))
            let src=CGRect(x:0,y:0,width:sw,height:sh)
            let aspect=Double(sw)/Double(sh)
            var plate=CIImage(color:colour(0x4F91BA)).cropped(to:src)
            let marks:[UInt32]=[0xDE9942,0x589D63,0x2A467A,0xDFDFE1,0x562E91]
            for (i,c) in marks.enumerated() {
                let r=CGRect(x:sw*(3+4*i)/24,y:sh*(3+i)/24,width:sw/9,height:sh*(3+i)/12)
                plate=CIImage(color:colour(c)).cropped(to:r).composited(over:plate)
            }
            try save(plate,"source-\(index)",src)
            let screen=try XCTUnwrap(CIImage(contentsOf:folder.appendingPathComponent("source-\(index).png")))
            for variant in 0...3 {
                let name="frame-\(index)-\(variant)"
                let canvas=CompositionSize(width:portrait ? 480:832,height:portrait ? 832:480)
                let stage=CGRect(x:0,y:0,width:canvas.width,height:canvas.height)
                var p=RecorderProject(title:"DogSC",capture:CaptureConfiguration(source:.display,captureFrameRate:.fps30,
                    captureCodec:.h264,recordsSystemAudio:false,recordsMicrophone:false,recordsCamera:false),
                    timeline:ProjectTimeline(sourceSequence:seq),media:manifest)
                p.canvas.screenFrame=style
                p.canvas.shadowStrength=variant<2 ? 0:0.28
                p.canvas.borderWidth=variant==1 ? 5:0
                p.canvas.insetOpacity=variant==1 ? 0.8:0.125
                p.canvas.screenFrameTitle=variant==1 ? "DogSC":""
                p.canvas.screenFrameBrowserAddress=variant==1 ? "example.com":""
                if variant==3 {
                    let timing=TransitionTiming(startTime:0,duration:2.4,leadInDuration:0.3,returnDuration:0.5)
                    let target=ScreenMotionState(position:.init(x:0.50,y:0.50),scale:1.04,
                        rotationX:12,rotationY:-19,rotationZ:6,perspective:0.71)
                    p.timeline.screenMotionClips=[ScreenMotionClip(timing:timing,target:target,origin:.manual,dynamicTilt:false)]
                }
                let frame=FrameSceneEvaluator.scene(project:p,time:1,outputDuration:4,frameRate:30,canvasSize:canvas,
                        sourceAspectRatio:aspect,cameraSourceSize:nil,pointerTrack:plan.pointer,
                        cameraTimeline:plan.camera,recordingSourceID:RecordingSource.primaryID)
                let image=SharedFrameRenderer.render(scene:frame,resources:SharedFrameRenderResources(screen:screen),
                    over:CIImage(color:colour(0x506884)).cropped(to:stage))
                try save(image,name,stage)
                let r=frame.screen.finalRect
                let q=frame.screen.projectedQuad
                let quad=[q.topLeft,q.topRight,q.bottomRight,q.bottomLeft].flatMap{[$0.x,$0.y]}
                let row:[String:Any]=["name":name,"style":style.rawValue,"width":Int(canvas.width),"height":Int(canvas.height),
                    "source":"source-\(index).png","variant":variant,"rect":[r.x,r.y,r.width,r.height],"quad":quad]
                table.append(row)
            }
        }
        var bg=[[String:Any]]()
        let backgrounds:[BackgroundSource]=[.pattern(.obsidianGrid),.pattern(.engineeringWhiteGrid),
            .pattern(.midnightDots),.pattern(.architecturalDots),.pattern(.isometricMesh),
            .dynamicFlow(.cyberDriftGrid),.dynamicFlow(.starfieldDots),.dynamicFlow(.auroraFluid)]
        for (index,source) in backgrounds.enumerated() {
            for j in 0...8 {
                let name="bg-\(index)-\(j)"
                let seconds=[0.0,0.2,1.0,1.3,2.5,11.2,13.5,21.7,67.5][j]
                let gain=[1.0,0.5,1.0,0.38,1.0,0.9,0.0,1.0,1.0][j]
                let scale=[1.0,1.0,1.0,1.2,0.4,2.78,6.0,6.0,1.0][j]
                let stage=CGRect(x:0,y:0,width:j==8 ? 1920:640,height:j==8 ? 1080:360)
                let scene=FrameBackgroundScene(source:source,blurRadius:0,patternScale:scale,patternOpacity:gain)
                let image=SharedFrameRenderer.backgroundImage(scene:scene,canvasRect:stage,wallpaperSource:nil,time:seconds)
                try save(image,name,stage)
                bg.append(["name":name,"index":index,"scale":scale,"opacity":gain,"time":seconds])
            }
        }
        let data=try JSONSerialization.data(withJSONObject:["frames":table,"backgrounds":bg],options:[.prettyPrinted,.sortedKeys])
        try data.write(to:folder.appendingPathComponent("reference.json"))
    }
}
