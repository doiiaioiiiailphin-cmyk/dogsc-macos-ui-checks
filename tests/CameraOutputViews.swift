// Camera aperture, mirror and border captures. All inputs are synthetic.
import CoreImage
import RecorderCore
import XCTest
@testable import DogSCApp

final class CameraOutputViews: XCTestCase {
    @MainActor func testCameraPixelLayout() throws {
        let folder=URL(fileURLWithPath:try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"]),isDirectory:true)
        let ctx=CIContext()
        let space=try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        func colour(_ hex:UInt32) -> CIColor {
            let c=HexColor(rgb24:hex).components
            return CIColor(red:c.red,green:c.green,blue:c.blue)
        }
        func save(_ plane:CIImage,_ key:String,_ rect:CGRect) throws {
            try ctx.writePNGRepresentation(of:plane.cropped(to:rect), to:folder.appendingPathComponent(key+".png"),
                                            format:.RGBA8,colorSpace:space)
        }
        let manifest=ProjectMediaManifest(screen:ProjectMediaReference(relativePath:"media/plate.mp4"),
                                           camera:ProjectMediaReference(relativePath:"media/secondary.mp4"))
        let seq=SourceSequence.edited([RecordingSegment(sourceStart:0,sourceDuration:4)])
        let range=MediaTimeRange(start:0,duration:4)!
        let source=RecordingSourceMedia(manifest:manifest,videoRange:range,cameraRange:range)
        let plan=try ProjectTimelineMediaPlan(sourceSequence:seq,sources:[RecordingSource.primaryID:source])
        let screenBox=CGRect(x:0,y:0,width:640,height:360)
        let cameraBox=CGRect(x:0,y:0,width:640,height:480)
        try save(CIImage(color:colour(0x4F91BA)),"screen",screenBox)
        var plate=CIImage(color:colour(0x54244A)).cropped(to:cameraBox)
        for j in 0..<6 {
            for i in 0..<8 {
                let red=25+i*30
                let green=17+j*46
                let blue=(i*53+j*13)%256
                let c=UInt32((red<<16)+(green<<8)+blue)
                let r=CGRect(x:i*80,y:j*80,width:80,height:80)
                plate=CIImage(color:colour(c)).cropped(to:r).composited(over:plate)
            }
        }
        try save(plate,"secondary",cameraBox)
        let screen=try XCTUnwrap(CIImage(contentsOf:folder.appendingPathComponent("screen.png")))
        let camera=try XCTUnwrap(CIImage(contentsOf:folder.appendingPathComponent("secondary.png")))
        var table=[[String:Any]]()
        for (index,shape) in CameraShape.allCases.enumerated() {
            for variant in 0...6 {
                let name="camera-\(index)-\(variant)"
                let canvas=CompositionSize(width:variant==6 ? 480:832,height:variant==6 ? 832:480)
                let stage=CGRect(x:0,y:0,width:canvas.width,height:canvas.height)
                var p=RecorderProject(title:"DogSC",capture:CaptureConfiguration(source:.display,captureFrameRate:.fps30,
                    captureCodec:.h264,recordsSystemAudio:false,recordsMicrophone:false,recordsCamera:true),
                    timeline:ProjectTimeline(sourceSequence:seq),media:manifest)
                p.canvas.shadowStrength=0
                p.camera=CameraStyle(shape:shape)
                if variant != 0 {
                    p.camera.borderWidth=variant==4 ? 8:0
                    p.camera.shadowStrength=variant==5 ? 0.5:0
                    p.camera.isMirrored=variant != 2
                    p.camera.contentPosition=NormalizedPoint(x:0.27,y:0.71)
                    p.camera.contentScale=1.7
                    p.camera.roundness=variant==3 ? 0:0.86
                    p.camera.position=NormalizedPoint(x:0.24,y:0.65)
                    p.camera.size=0.44
                    p.camera.isFullscreen=variant==6
                }
                let frame=FrameSceneEvaluator.scene(project:p,time:1,outputDuration:4,frameRate:30,canvasSize:canvas,
                    sourceAspectRatio:640.0/360.0,cameraSourceSize:CompositionSize(width:640,height:480),
                    pointerTrack:plan.pointer,cameraTimeline:plan.camera,recordingSourceID:RecordingSource.primaryID)
                let image=SharedFrameRenderer.render(scene:frame,resources:SharedFrameRenderResources(screen:screen,camera:camera),
                    over:CIImage(color:colour(0x506884)).cropped(to:stage))
                try save(image,name,stage)
                let cam=try XCTUnwrap(frame.camera)
                let r=cam.rect
                let crop=try XCTUnwrap(cam.contentFill).visibleSource
                let row:[String:Any]=["name":name,"shape":shape.rawValue,"width":Int(canvas.width),"height":Int(canvas.height),
                    "variant":variant,"rect":[r.x,r.y,r.width,r.height],"crop":[crop.x,crop.y,crop.width,crop.height],
                    "radius":cam.cornerRadius,"border":cam.borderWidth,"opacity":cam.opacity,"mirrored":cam.isMirrored,
                    "focus":[cam.sourceFocus.x,cam.sourceFocus.y],"scale":cam.contentScale,
                    "shadow":[cam.shadow?.radius ?? 0,cam.shadow?.offset.y ?? 0,cam.shadow?.opacity ?? 0]]
                table.append(row)
            }
        }
        let data=try JSONSerialization.data(withJSONObject:table,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:folder.appendingPathComponent("reference.json"))
    }
}
