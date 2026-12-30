// A deterministic export test. Uses only synthetic rectangles and text.
import CoreImage
import XCTest
import RecorderCore
@testable import DogSCApp

final class ChromeViews: XCTestCase {
    @MainActor func testFrameChrome() throws {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"])
        let folder = URL(fileURLWithPath:root, isDirectory:true)
        let manifest = ProjectMediaManifest(screen:ProjectMediaReference(relativePath:"media/plate.mp4"))
        let seq = SourceSequence.edited([RecordingSegment(sourceStart:0,sourceDuration:4)])
        let source = RecordingSourceMedia(manifest:manifest,videoRange:MediaTimeRange(start:0,duration:4)!,cameraRange:nil,pointerEvents:[])
        let plan = try ProjectTimelineMediaPlan(sourceSequence:seq,sources:[RecordingSource.primaryID:source])
        let context = CIContext()
        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        let styles:[ScreenFrameStyle] = [.windowLight,.windowDark,.browserLight,.browserDark,.devicePhone,
            .deviceTablet,.devicePhonePortrait,.devicePhoneLandscape,.deviceTabletPortrait,.deviceTabletLandscape]
        var results = [[String:Any]]()
        for (index,style) in styles.enumerated() {
            for size in 0..<3 {
                let name = "\(index)-\(size)"
                var p=RecorderProject(title:"DogSC",capture:CaptureConfiguration(source:.display,captureFrameRate:.fps30,
                    captureCodec:.h264,recordsSystemAudio:false,recordsMicrophone:false,recordsCamera:false),
                    timeline:ProjectTimeline(sourceSequence:seq),media:manifest)
                p.canvas.screenFrame=style
                p.canvas.screenFrameToolbarScale=[1.0,1.3,0.8][size]
                p.canvas.screenFrameTitle=["","DogSC","标题 · DogSC"][size]
                p.canvas.screenFrameBrowserAddress=["","example.com","example.com/sample"][size]
                let portrait = (index == 4 || index == 5) ? size == 1 : index == 6 || index == 8
                let ratio = [4,6,7].contains(index) ? 19.5/9.0 : (index >= 5 ? 4.0/3.0 : 16.0/9.0)
                let aspect=portrait ? 1/ratio : ratio
                let long=[640.0,960.0,1280.0][size],short=long*0.625
                let canvas=CompositionSize(width:portrait ? short : long,height:portrait ? long : short)
                let stage=CGRect(x:0,y:0,width:canvas.width,height:canvas.height)
                let frame=FrameSceneEvaluator.scene(project:p,time:1,outputDuration:4,frameRate:30,canvasSize:canvas,
                        sourceAspectRatio:aspect,cameraSourceSize:nil,pointerTrack:plan.pointer,
                        cameraTimeline:plan.camera,recordingSourceID:RecordingSource.primaryID)
                guard case let .chrome(chrome) = frame.screen.decoration else {
                    XCTFail("Missing \(name)"); continue
                }
                let extent=SharedFrameRenderer.coreImageRect(from:chrome.outerRect,canvasHeight:stage.height)
                let bg=SharedFrameChromeRenderer.background(chrome,canvasRect:stage,renderExtent:extent)
                let fg=SharedFrameChromeRenderer.foreground(chrome,canvasRect:stage,renderExtent:extent)
                let clear=CIImage(color:.clear).cropped(to:stage)
                let content=SharedFrameRenderer.coreImageRect(from:chrome.contentRect,canvasHeight:stage.height)
                let mask=ContinuousCornerMask.mask(rect:content,radius:chrome.contentCornerRadius)
                let field=CIImage(color:CIColor(red:0.31,green:0.57,blue:0.73)).cropped(to:content)
                let result=field.applyingFilter("CIBlendWithMask",parameters:[
                    kCIInputBackgroundImageKey:bg,kCIInputMaskImageKey:mask])
                let mounted=(fg ?? clear).composited(over:result)
                let grey=CIImage(color:CIColor(red:0.5,green:0.5,blue:0.5)).cropped(to:stage)
                for (label,image) in [("background",bg),("foreground",fg ?? clear),("mask",mask),("filled",mounted.composited(over:grey))] {
                    try context.writePNGRepresentation(of:image.composited(over:clear).cropped(to:stage),
                        to:folder.appendingPathComponent("\(name)-\(label).png"),format:.RGBA8,colorSpace:space)
                }
                let rects=[chrome.outerRect,chrome.toolbarRect,chrome.contentRect].map { [$0.x,$0.y,$0.width,$0.height] }
                let palette=[chrome.surfaceColor,chrome.toolbarColor,chrome.separatorColor,chrome.fieldColor,chrome.glyphColor].map(\.rgb24)
                results.append(["name":name,"style":style.rawValue,"kind":String(describing:chrome.kind),
                    "width":Int(stage.width),"height":Int(stage.height),"aspect":aspect,"rects":rects,"palette":palette,
                    "radii":[chrome.outerCornerRadius,chrome.contentCornerRadius],
                    "title":chrome.title,"address":chrome.browserAddress])
            }
        }
        try JSONSerialization.data(withJSONObject:results,options:[.prettyPrinted,.sortedKeys])
            .write(to:folder.appendingPathComponent("reference.json"))
    }
}
