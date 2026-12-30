// Standalone XCTest of the unmodified EditorLibraryRail in the isolated QA host.
// It constructs no project, launches no app or provider, and invokes no actions.
import AppKit
import SwiftUI
import XCTest
@testable import DogSCApp

final class LibraryViews: XCTestCase {
    typealias Page = EditorLibraryPanel.Page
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
    func sample(_ name:String, page:Page?, height:CGFloat, dark:Bool,
                folder:URL, lang:String) async throws {
        let width = EditorLibraryRail.width
        let view = EditorLibraryRail(selected:page, onOpen:{ _ in XCTFail("Unexpected input") })
            .frame(width:width,height:height)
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
        try await Task.sleep(nanoseconds:350_000_000)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:rep)
        let png = try XCTUnwrap(rep.representation(using:.png,properties:[:]))
        let theme = dark ? "dark" : "light"
        let key = [lang,theme,name,String(Int(width)),String(Int(height))].joined(separator:"-")
        let path = folder.appendingPathComponent(key)
        var metadata:Record = ["name":key,"renderer":"AppKit NSView.cacheDisplay",
            "config":["locale":lang,"appearance":theme,"scenario":name,
                      "selection":page?.rawValue ?? "","captureStarted":false],
            "contentSize":[host.bounds.width,host.bounds.height],
            "size":[host.bounds.width,host.bounds.height],
            "pages":Page.allCases.map { ["key":$0.rawValue,"title":$0.title,"heading":$0.heading] },
            "accessibility":accessible(host,panel)]
        if #available(macOS 15.0,*), let dir=ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"] {
            metadata["textInventory"]=try await LayoutProbe().textInventory(view,panel,dark,png,
                URL(fileURLWithPath:dir,isDirectory:true),key)
        }
        let bytes = try JSONSerialization.data(withJSONObject:metadata,options:[.sortedKeys])
        try bytes.write(to:path.appendingPathExtension("json"),options:.atomic)
        try png.write(to:path.appendingPathExtension("png"),options:.atomic)
    }

    @MainActor
    func testLibraryRail() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"]=="true", let root=env["DOGSC_UI_OUT"] else {
            throw XCTSkip("Isolated CI fixture only")
        }
        let folder = URL(fileURLWithPath:root,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let app = NSApplication.shared
        let original = app.appearance
        defer { app.appearance=original }
        let scenarios:[(String, Page?)] = [
            ("none",nil), ("media",.media), ("titles",.titles),
            ("captions",.subtitles), ("music",.sound), ("assistant",.ai)
        ]
        for language in [AppLanguagePreference.simplifiedChinese,AppLanguagePreference.english] {
            AppLocalization.shared.apply(language)
            let lang = language == .english ? "en":"zh-Hans"
            for dark in [false,true] {
                app.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                // Real rail includes the 80-pt utilities. Observe complete
                // rows at 55, 42 and 30 pt with every selection (and none).
                for (name,page) in scenarios {
                    for height:CGFloat in [645,324,264] {
                        try await sample(name,page:page,height:height,dark:dark,folder:folder,lang:lang)
                    }
                }
                // Observe both sides of the compact, caption visibility and
                // scrolling thresholds without editing any control geometry.
                for height:CGFloat in [460,459,289,284,249] {
                    try await sample("media",page:.media,height:height,dark:dark,folder:folder,lang:lang)
                }
            }
        }
    }
}
