// Independent measurement host. Builds the original inspector in an unmodified
// DogSCApp module. Only public view, layer and accessibility properties are used.
import AppKit
import SwiftUI
import RecorderCore
import XCTest
@testable import DogSCApp

// Resolve public SwiftUI text anchors in a second host. Each measured line is
// printed in an isolated row in runner scratch space for font inspection. No
// glyph, PDF file, rasterized text or font file leaves that temporary directory.
@available(macOS 15.0, *)
private struct MeasuredLine: @unchecked Sendable {
    let origin:CGPoint
    let row:Text.Layout.Line
    let truncated:Bool
    let index:Int
}
@available(macOS 15.0, *)
private final class LayoutReceiver: @unchecked Sendable {
    private let lock=NSLock()
    private var items=[MeasuredLine]()
    func replace(_ rows:[MeasuredLine]) {
        lock.lock()
        items=rows
        lock.unlock()
    }
    func take()->[MeasuredLine] {
        lock.lock()
        defer {lock.unlock()}
        return items
    }
}

@available(macOS 15.0,*)
private struct MeasuredLines: View {
    let rows:[MeasuredLine]
    var body:some View {
        Canvas { context,_ in
            for (i,item) in rows.enumerated() {
                let b=item.row.typographicBounds
                var copy=context
                copy.translateBy(x:8-b.origin.x,y:CGFloat(48*i+30)-b.origin.y)
                copy.draw(item.row)
            }
        }
        .frame(width:1024,height:CGFloat(rows.count*48))
    }
}


final class ControlViews: XCTestCase {
    typealias Record = [String:Any]
    @MainActor
    func rgba(_ input:NSColor?) -> [CGFloat]? {
        guard let c=input?.usingColorSpace(.sRGB) else {return nil}
        return [c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent]
    }
    @MainActor
    func color(_ v:CGColor?) -> [CGFloat]? {
        guard let v else {return nil}
        return rgba(NSColor(cgColor:v))
    }
    @MainActor
    func box(_ r:CGRect) -> [CGFloat] {
        [r.minX,r.minY,r.width,r.height].map { $0.isFinite ? $0 : 0 }
    }
    @MainActor
    func font(_ value:NSFont) -> Record {
        return ["name":value.fontName,"points":value.pointSize,"ascender":value.ascender,
                "descender":value.descender,"leading":value.leading,"capHeight":value.capHeight,
                "xHeight":value.xHeight,"traits":value.fontDescriptor.symbolicTraits.rawValue]
    }
    @MainActor
    func inspect(_ host:NSView) -> [Record] {
        var entries=[Record]()
        let base=host.bounds
        @MainActor func visit(_ view:NSView,_ parent:Int,_ depth:Int) {
            guard entries.count<1500,depth<45 else{return}
            let idx=entries.count
            var r=host.convert(view.bounds,from:view)
            if !host.isFlipped {r.origin.y=base.height-r.maxY}
            var row:Record=["idx":idx,"parent":parent,"depth":depth,
                "class":String(describing:type(of:view)),"box":box(r),"hidden":view.isHiddenOrHasHiddenAncestor,
                "id":view.identifier?.rawValue ?? "","alpha":view.alphaValue,"flipped":view.isFlipped]
            if let c=view as? NSControl {
                row["enabled"]=c.isEnabled
                row["sizeClass"]=c.controlSize.rawValue
                if let f=c.font {row["font"]=font(f)}
                if let b=c as? NSButton {row["state"]=b.state.rawValue;row["label"]=b.title}
                if let t=c as? NSTextField, !(t is NSSecureTextField) {
                    row["label"]=String(t.stringValue.prefix(180))
                    row["textRGBA"]=rgba(t.textColor)
                    row["fieldRGBA"]=rgba(t.backgroundColor)
                }
            }
            if let layer=view.layer {
                var style:Record=["cornerRadius":layer.cornerRadius,
                                  "curve":layer.cornerCurve.rawValue,"borderWidth":layer.borderWidth,
                                  "opacity":layer.opacity,"contentsScale":layer.contentsScale,
                                  "shadowRadius":layer.shadowRadius,"shadowOpacity":layer.shadowOpacity,
                                  "shadowOffset":[layer.shadowOffset.width,layer.shadowOffset.height],
                                  "clips":layer.masksToBounds]
                style["background"]=color(layer.backgroundColor)
                style["border"]=color(layer.borderColor)
                style["shadow"]=color(layer.shadowColor)
                row["layer"]=style
            }
            entries.append(row)
            for v in view.subviews {visit(v,idx,depth+1)}
        }
        visit(host,-1,0)
        return entries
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
    @available(macOS 15.0,*)
    @MainActor
    private func textInventory<V:View>(_ view:V,_ panel:NSPanel,_ dark:Bool,_ original:Data,_ dir:URL,
                                      _ name:String) async throws ->Record {
        let receiver=LayoutReceiver()
        let sample=view.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            GeometryReader { proxy in
                let _ = receiver.replace(layouts.enumerated().flatMap { (i,entry) in
                    entry.layout.map {line in
                        MeasuredLine(origin:proxy[entry.origin],row:line,truncated:entry.layout.isTruncated,index:i)
                    }
                })
                Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        let second=NSHostingView(rootView:sample)
        panel.contentView=second
        second.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:350_000_000)
        second.layoutSubtreeIfNeeded()
        second.displayIfNeeded()
        var same=false
        if let rep=second.bitmapImageRepForCachingDisplay(in:second.bounds) {
            second.cacheDisplay(in:second.bounds,to:rep)
            same=rep.representation(using:.png,properties:[:]) == original
        }
        let rows=receiver.take()
        var lines=[Record]()
        for (i,item) in rows.enumerated() {
            let line=item.row.typographicBounds
            let frame=line.rect.offsetBy(dx:item.origin.x,dy:item.origin.y)
            let fields:Record=["index":i,"viewIndex":item.index,"box":box(frame),
                    "anchor":[item.origin.x,item.origin.y],
                    "baseline":[line.origin.x+item.origin.x,line.origin.y+item.origin.y],
                    "ascent":line.ascent,"descent":line.descent,"leading":line.leading,
                    "truncated":item.truncated,"runs":item.row.count]
            lines.append(fields)
        }
        if !rows.isEmpty && rows.count<260 {
            var media=CGRect(x:0,y:0,width:1024,height:CGFloat(rows.count*48))
            let file=dir.appendingPathComponent(name+"-text.pdf")
            if let ctx=CGContext(file as CFURL,mediaBox:&media,nil) {
                ctx.beginPDFPage(nil)
                let texts=MeasuredLines(rows:rows).environment(\.colorScheme,dark ? .dark : .light)
                let renderer=ImageRenderer(content:texts)
                renderer.render(rasterizationScale:1) {_,draw in draw(ctx)}
                ctx.endPDFPage()
                ctx.closePDF()
            }
        }
        return ["observedSamePNG":same,"lines":lines]
    }

    @MainActor
    func sample(_ page:EditorSettingsPage?,width:CGFloat,height:CGFloat,dark:Bool,
                folder:URL,lang:String) async throws {
        let data=RecorderProject(title:"DogSC Fixture")
        let store=EditorStore(document:ProjectDocument(project:data),selection:.canvas)
        let session=EditorMediaSession()
        let player=EditorPlaybackController()
        let body=EditorInspectorView(editorStore:store,mediaSession:session,playbackController:player,
            selectedInspector:.constant(.frame),isCameraSyncEditing:.constant(false),
            settingsPage:.constant(page),visibleTimelineTracks:.constant([]),
            isCropping:false,cropDraft:.constant(NormalizedCrop()),contentWidth:width,contentHeight:height,
            canCollapse:true,onChooseWallpaper:{nil},onError:{_ in})
        let view=body.frame(width:width,height:height).background(EditorTheme.panelSurface)
            .environment(\.colorScheme,dark ? .dark : .light)
            .environment(\.locale,AppLocalization.shared.locale)
        let host=NSHostingView(rootView:view)
        let panel=NSPanel(contentRect:NSRect(x:80,y:50,width:width,height:height),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false
        panel.ignoresMouseEvents=true
        panel.contentView=host
        panel.orderFrontRegardless()
        defer {panel.orderOut(nil);panel.close()}
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:350_000_000)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rep=try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:rep)
        let png=try XCTUnwrap(rep.representation(using:.png,properties:[:]))
        let theme=dark ? "dark" : "light"
        let name=[lang,theme,page?.rawValue ?? "overview",String(Int(width)),String(Int(height))].joined(separator:"-")
        let path=folder.appendingPathComponent(name)
        var palette=Record()
        let colors:[String:Color]=["page":EditorTheme.backgroundDeep,"sheet":EditorTheme.panelSurface,"tools":EditorTheme.toolSurface,
             "raised":EditorTheme.panelRaised,"inset":EditorTheme.inset,"title":EditorTheme.primaryText,"body":EditorTheme.bodyText,
             "secondary":EditorTheme.secondaryText,"mark":EditorTheme.tertiaryText,"focus":EditorTheme.focus,"action":EditorTheme.accent,
             "inverse":EditorTheme.onAccentFill,"signal":EditorTheme.destructiveText,"selection":EditorTheme.selectionWash,
             "cardFill":EditorTheme.cardFill,"sliderInk":EditorTheme.sliderInk,"sliderRail":EditorTheme.sliderRail,
             "controlWell":EditorTheme.controlWell,"hairline":EditorTheme.hairline,"groupSurface":EditorTheme.groupSurface]
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            for (key,token) in colors {palette[key]=rgba(NSColor(token))}
        }
        let config:Record=["locale":lang,"appearance":theme,"width":width,"height":height,"captureStarted":false]
        var meta:Record=["renderer":"AppKit NSView.cacheDisplay","name":name,"config":config,
             "contentSize":[host.bounds.width,host.bounds.height],"palette":palette,"views":inspect(host),
             "accessibility":accessible(host,panel)]
        let bytes=try JSONSerialization.data(withJSONObject:meta,options:[.sortedKeys])
        try bytes.write(to:path.appendingPathExtension("json"),options:.atomic)
        try png.write(to:path.appendingPathExtension("png"),options:.atomic)
        if let staging=ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"] {
            let scratch=URL(fileURLWithPath:staging,isDirectory:true)
            // Measure the same window after saving the actual screenshot. Keep
            // redirected print and SwiftUI rendering observations independent.
            let data=host.dataWithPDF(inside:host.bounds)
            try data.write(to:scratch.appendingPathComponent(name+"-view.pdf"))
            @MainActor func scrolls(_ v:NSView) -> [NSScrollView] {
                if let s=v as? NSScrollView {return [s]}
                return v.subviews.flatMap {scrolls($0)}
            }
            if let doc=scrolls(host).first?.documentView,doc.bounds.width>0,doc.bounds.height>0 {
                let file=scratch.appendingPathComponent(name+"-document.pdf")
                try doc.dataWithPDF(inside:doc.bounds).write(to:file)
            }
            let file=scratch.appendingPathComponent(name+"-swift.pdf")
            var media=CGRect(x:0,y:0,width:width,height:height)
            if let ctx=CGContext(file as CFURL,mediaBox:&media,nil) {
                ctx.beginPDFPage(nil)
                let renderer=ImageRenderer(content:view)
                renderer.proposedSize=ProposedViewSize(width:width,height:height)
                renderer.render(rasterizationScale:1) {_,draw in draw(ctx)}
                ctx.endPDFPage()
                ctx.closePDF()
            }
            if #available(macOS 15.0,*) {
                meta["textInventory"]=try await textInventory(view,panel,dark,png,scratch,name)
                let fields=try JSONSerialization.data(withJSONObject:meta,options:[.sortedKeys])
                try fields.write(to:path.appendingPathExtension("json"),options:.atomic)
            }
        }
    }
    @MainActor
    func testParameters() async throws {
        let env=ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"]=="true", let root=env["DOGSC_UI_OUT"] else {throw XCTSkip("Isolated CI fixture only")}
        let folder=URL(fileURLWithPath:root,isDirectory:true).appendingPathComponent("controls",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let original=NSApplication.shared.appearance
        defer{ NSApplication.shared.appearance=original }
        for language in [AppLanguagePreference.simplifiedChinese,AppLanguagePreference.english] {
            AppLocalization.shared.apply(language)
            for dark in [false,true] {
                NSApplication.shared.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
                var pages:[EditorSettingsPage?]=[nil]
                for tab in EditorSettingsPage.allCases {pages.append(tab)}
                for page in pages {
                    for width:CGFloat in [322,408] {
                        try await sample(page,width:width,height:645,dark:dark,folder:folder,lang:language == .english ? "en":"zh-Hans")
                    }
                }
            }
        }
    }
}
