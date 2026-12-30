// Offline XCTest host. All controls, layout and state are the original DogSCApp.
// Only the synthetic timeline and a read-only capture of this NSHostingView live here.
import AppKit
import SwiftUI
import RecorderCore
import XCTest
@testable import DogSCApp

final class SingleViews: XCTestCase {
    typealias Record = [String:Any]
    func box(_ r:CGRect) -> [CGFloat] {
        [r.minX,r.minY,r.width,r.height].map { $0.isFinite ? $0 : 0 }
    }

    @MainActor
    func accessible(_ host:NSView, _ window:NSWindow) -> [Record] {
        var rows=[Record]()
        let root=window.convertToScreen(host.convert(host.bounds,to:nil))
        var seen=Set<ObjectIdentifier>()
        @MainActor func read(_ item:NSObject,_ parent:Int,_ depth:Int) {
            guard rows.count<1200, depth<32,seen.insert(ObjectIdentifier(item)).inserted else{return}
            @MainActor func attr(_ key:String)->Any? {
                item.responds(to:NSSelectorFromString(key)) ? item.value(forKey:key) : nil
            }
            let idx=rows.count
            var info:Record=["idx":idx,"parent":parent,"depth":depth]
            if let r=(attr("accessibilityFrame") as? NSValue)?.rectValue {
                info["box"]=box(CGRect(x:r.minX-root.minX,y:root.maxY-r.maxY,width:r.width,height:r.height))
            }
            for key in ["Role","Identifier","Label","Help","Title","Value","MinValue","MaxValue","Selected","Enabled","Expanded"] {
                guard let value=attr("accessibility"+key) else{continue}
                if let text=value as? String, !text.isEmpty {info[key]=String(text.prefix(180))}
                if let n=value as? NSNumber,n.doubleValue.isFinite {info[key]=n}
            }
            rows.append(info)
            for child in attr("accessibilityChildren") as? [NSObject] ?? [] {read(child,idx,depth+1)}
        }
        read(host,-1,0)
        return rows
    }

    @MainActor
    func sample(_ name:String, width:CGFloat, height:CGFloat, dark:Bool,
                folder:URL, lang:String) async throws {
        var data = RecorderProject(title:"DogSC Fixture")
        let first = RecordingSegment(sourceStart:0,sourceDuration:3)
        let second = RecordingSegment(sourceStart:3,sourceDuration:3)
        let t0 = OverlayTiming(startTime:0,duration:2)
        let t1 = OverlayTiming(startTime:3,duration:2)
        let still = StickerClip(timing:t0,relativePath:"fixture.png")
        let other = StickerClip(timing:t1,relativePath:"fixture.png",width:0.48,rotationDegrees:30,borderWidth:4)
        let video = VideoClip(timing:t1,sourcePath:"fixture.mp4")
        let box1 = MosaicClip(timing:t0,style:.spotlight)
        let box2 = MosaicClip(timing:t1,style:.spotlight,intensity:0.8,transitionStyle:.linear)
        let audio1 = AudioClip(timing:t0,sourcePath:"fixture.m4a")
        let audio2 = AudioClip(timing:t1,sourcePath:"fixture.m4a",volume:0.35,isMuted:true)
        let cue1 = SubtitleCue(timing:t0,text:"First")
        let cue2 = SubtitleCue(timing:t1,text:"Second")
        let zoom1 = ZoomAnimationClip(startTime:0,endTime:2)
        let zoom2 = ZoomAnimationClip(startTime:3,endTime:5,scale:1.8,origin:.automatic)
        let screen = ScreenMotionClip(timing:TransitionTiming(startTime:0),target:ScreenMotionState())
        let camera = CameraMotionClip(timing:TransitionTiming(startTime:0),target:CameraMotionState())
        let lens = ScreenEffectClip(timing:t1,lens:RecordingLens())
        data.timeline.sourceSequence = .edited([first,second])
        data.timeline.stickerClips = [still,other]
        data.timeline.mosaicClips = [box1,box2]
        data.timeline.videoClips = [video]
        data.timeline.audioClips = [audio1,audio2]
        data.timeline.subtitleCues = [cue1,cue2]
        data.timeline.zoomClips = [zoom1,zoom2]
        data.timeline.screenMotionClips = [screen]
        data.timeline.cameraMotionClips = [camera]
        data.timeline.screenEffectClips = [lens]
        let blur = MosaicClip(timing:t1,style:.blur)
        let animation = AnimationClip(timing:t0,sourcePath:"fixture.riv")
        data.timeline.mosaicClips.append(blur)
        data.timeline.animationClips = [animation]
        let selection:EditorSelection
        switch name {
        case "segment": selection = .primarySegment(first.id)
        case "sticker": selection = .sticker(still.id)
        case "video": selection = .videoClip(video.id)
        case "blur": selection = .mosaic(blur.id)
        case "spotlight": selection = .mosaic(box1.id)
        case "sound": selection = .audioClip(audio2.id)
        case "camera": selection = .camera
        case "cameraMotion": selection = .cameraMotion(camera.id)
        case "zoom": selection = .zoom(zoom1.id)
        case "autoZoom": selection = .zoom(zoom2.id)
        case "tilt": selection = .screenMotion(screen.id)
        case "screenEffect": selection = .screenEffect(lens.id)
        case "subtitle": selection = .subtitle(cue1.id)
        case "animation": selection = .animation(animation.id)
        case "crop": selection = .crop
        case "zoomTrack": selection = .zoomTrack
        case "tiltTrack": selection = .screenMotionTrack
        case "cursor": selection = .cursor
        case "screen": selection = .screen
        case "system": selection = .audio(.system)
        case "microphone": selection = .audio(.microphone)
        default: XCTFail("Unexpected fixture"); return
        }
        let store = EditorStore(document:ProjectDocument(project:data),selection:selection)
        let session = EditorMediaSession()
        let player = EditorPlaybackController()
        let body = EditorInspectorView(editorStore:store,mediaSession:session,playbackController:player,
            selectedInspector:.constant(.frame),isCameraSyncEditing:.constant(false),
            settingsPage:.constant(nil),visibleTimelineTracks:.constant([]),
            isCropping:false,cropDraft:.constant(NormalizedCrop()),contentWidth:width,contentHeight:height,
            canCollapse:true,onChooseWallpaper:{nil},onError:{_ in})
        let view = body.frame(width:width,height:height).background(EditorTheme.panelSurface)
            .environment(\.colorScheme,dark ? .dark : .light)
            .environment(\.locale,AppLocalization.shared.locale)
        let host = NSHostingView(rootView:view)
        let panel = NSPanel(contentRect:NSRect(x:80,y:50,width:width,height:height),
            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:360_000_000)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:rep)
        let png = try XCTUnwrap(rep.representation(using:.png,properties:[:]))
        let theme = dark ? "dark" : "light"
        let key = [lang,theme,name,String(Int(width)),String(Int(height))].joined(separator:"-")
        let path = folder.appendingPathComponent(key)
        var metadata:Record = ["name":key,"renderer":"AppKit NSView.cacheDisplay",
            "config":["locale":lang,"appearance":theme,"scenario":name,"captureStarted":false],
            "contentSize":[host.bounds.width,host.bounds.height],
            "selectedAfter":store.selection==selection,
            "size":[host.bounds.width,host.bounds.height],"accessibility":accessible(host,panel)]
        if #available(macOS 15.0,*), let dir=ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"] {
            metadata["textInventory"]=try await LayoutProbe().textInventory(view,panel,dark,png,
                URL(fileURLWithPath:dir,isDirectory:true),key)
        }
        let bytes = try JSONSerialization.data(withJSONObject:metadata,options:[.sortedKeys])
        try bytes.write(to:path.appendingPathExtension("json"),options:.atomic)
        try png.write(to:path.appendingPathExtension("png"),options:.atomic)
    }

    @MainActor
    func testSinglePanels() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"]=="true", let root=env["DOGSC_UI_OUT"] else {
            throw XCTSkip("Isolated CI fixture only")
        }
        let folder = URL(fileURLWithPath:root,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let app = NSApplication.shared
        let original = app.appearance
        defer { app.appearance=original }
        for language in [AppLanguagePreference.simplifiedChinese,AppLanguagePreference.english] {
            AppLocalization.shared.apply(language)
            let lang = language == .english ? "en":"zh-Hans"
            for dark in [false,true] {
                app.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                for name in ["segment","sticker","video","blur","spotlight","sound","camera","cameraMotion","zoom","autoZoom","tilt","screenEffect","subtitle","animation","crop","zoomTrack","tiltTrack","cursor","screen","system","microphone"] {
                    try await sample(name,width:322,height:645,dark:dark,folder:folder,lang:lang)
                    if ["segment","video","sound","cameraMotion","zoom","tilt","screenEffect","subtitle","animation","blur"].contains(name) {
                        try await sample(name,width:408,height:1490,dark:dark,folder:folder,lang:lang)
                    }
                }
            }
        }
    }
}
