// GitHub XCTest only. Capture public surfaces of the unmodified app with a scratch conversation.
// No bridge listener, account, provider, network, clipboard, global input or desktop capture.
import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import DogSCApp

final class AssistantHistoryViews: XCTestCase {
    @MainActor private func artwork(_ folder: URL) throws -> [String] {
        var result = [String]()
        for (index, dimensions) in [(160, 90), (90, 160), (122, 90)].enumerated() {
            let (w, h) = dimensions
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32))
            let pixel = try XCTUnwrap(bitmap.bitmapData)
            for y in 0..<h {
                for x in 0..<w {
                    let k = y * bitmap.bytesPerRow + 4 * x
                    pixel[k] = UInt8(x * 255 / w)
                    pixel[k + 1] = UInt8(y * 255 / h)
                    pixel[k + 2] = UInt8(180 - 40 * index)
                    pixel[k + 3] = 255
                }
            }
            let image = folder.appendingPathComponent("shot-\(index).png")
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: image, options: .withoutOverwriting)
            result.append(image.path)
        }
        result.append(folder.appendingPathComponent("unavailable.png").path)
        return result
    }

    // Traverse only AppKit accessibility attributes on this test's own hosting view.
    @MainActor private func inspect(_ view: NSView, _ panel: NSPanel) -> [[String:Any]] {
        var visited = Set<ObjectIdentifier>()
        var nodes = [[String:Any]]()
        let frame = panel.convertToScreen(view.convert(view.bounds, to: nil))
        @MainActor func visit(_ element: NSObject, _ depth: Int) {
            guard depth < 28, nodes.count < 450, visited.insert(ObjectIdentifier(element)).inserted else { return }
            func publicValue(_ key: String) -> Any? {
                guard element.responds(to: NSSelectorFromString(key)) else { return nil }
                return element.value(forKey: key)
            }
            if let rect = (publicValue("accessibilityFrame") as? NSValue)?.rectValue, rect.intersects(frame) {
                let label = publicValue("accessibilityLabel") as? String ?? ""
                let kind = publicValue("accessibilityRole") as? String ?? ""
                let box = [rect.minX - frame.minX, frame.maxY - rect.maxY, rect.width, rect.height]
                if box.allSatisfy({ $0.isFinite }) {
                    nodes.append(["role":kind, "label":label.contains("/") ? "" : String(label.prefix(128)), "box":box])
                }
            }
            for child in publicValue("accessibilityChildren") as? [NSObject] ?? [] { visit(child,depth + 1) }
        }
        visit(view,0)
        return nodes
    }

    @MainActor private func press(_ title: String, sample: String, rep: NSBitmapImageRep,
                                  host: NSView, panel: NSPanel) -> Bool {
        let allowed = ["操作记录","对照了原片画面","查看详情","展开全文"].map { appLocalized($0) }
        guard panel.contentView === host, host.window === panel, allowed.contains(title),
              host.bounds.size == CGSize(width:316,height:870),
              rep.pixelsWide==316, rep.pixelsHigh==870 else { return false }
        // These coordinates are from this exact test's original 316×870 captures (52703722818).
        // Check the test PNG for the expected coloured element and resolve its row order.
        func vivid(_ x: Int,_ y:Int) -> Bool {
            guard let c = rep.colorAt(x:x,y:y)?.usingColorSpace(.sRGB) else { return false }
            let components = [c.redComponent,c.greenComponent,c.blueComponent]
            return (components.max() ?? 0) - (components.min() ?? 0) > 0.29
        }
        let pointInImage: CGPoint
        if sample.hasSuffix("-messages-0"),title==allowed[3] {
            guard vivid(114,61) || vivid(114,869-61) else { return false }
            pointInImage = CGPoint(x:245,y:302)
        } else if sample.hasSuffix("-error-0"),title==allowed[2] {
            let x = sample.hasPrefix("en-") ? 238:150
            guard (vivid(32,172) || vivid(32,869-172)),
                  !vivid(x,180), !vivid(x,869-180) else { return false }
            pointInImage = CGPoint(x:CGFloat(x),y:172)
        } else if sample.hasSuffix("-history-0"),title==allowed[0] {
            guard vivid(32,218) || vivid(32,869-218) else { return false }
            pointInImage = CGPoint(x:111,y:113)
        } else if sample.hasSuffix("-history-1"),title==allowed[1] {
            // The review group is below the first gradient. Skip if the first press did not open it,
            // or the candidate row overlaps any thumbnail instead of the group disclosure.
            let y = 276
            guard vivid(57,201) || vivid(57,869-201) else { return false }
            for x in stride(from:48,through:286,by:6) {
                guard !vivid(x,y), !vivid(x,869-y) else { return false }
            }
            pointInImage = CGPoint(x:281,y:CGFloat(y))
        } else {
            return false
        }
        let bounds = host.convert(host.bounds, to:nil)
        let point = CGPoint(x:bounds.minX+pointInImage.x, y:bounds.maxY-pointInImage.y)
        guard bounds.contains(point) else { return false }
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,
                context:nil,eventNumber:0,clickCount:1,pressure:1), event.window === panel else { return false }
            panel.sendEvent(event)
        }
        return true
    }

    @MainActor private func printPanel<V:View>(_ content: V, name: String, size: CGSize,
            dark: Bool, actions: [String] = [], output: URL) async throws {
        let view = content.frame(width:size.width,height:size.height)
            .background(EditorTheme.panelSurface)
            .environment(\.colorScheme,dark ? .dark:.light)
            .environment(\.locale,AppLocalization.shared.locale)
        let host = NSHostingView(rootView:view)
        let panel = NSPanel(contentRect:NSRect(origin:CGPoint(x:80,y:80),size:size),
                            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        for index in 0...actions.count {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds:470_000_000)
            guard panel.contentView === host, host.window === panel else { throw XCTSkip("Panel unavailable") }
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            host.cacheDisplay(in:host.bounds,to:rep)
            let bytes = try XCTUnwrap(rep.representation(using:.png,properties:[:]))
            let stem = name+"-"+String(index)
            try bytes.write(to:output.appendingPathComponent(stem+".png"),options:.withoutOverwriting)
            let nodes = inspect(host,panel)
            var meta: [String:Any] = ["size":[size.width,size.height],"accessibility":nodes,
                                      "requested":index<actions.count]
            if #available(macOS 15.0,*),index==0,
               let dest = ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"], dest.hasPrefix("/") {
                let scratch = URL(fileURLWithPath:dest,isDirectory:true)
                let probe = NSPanel(contentRect:NSRect(origin:CGPoint(x:480,y:80),size:size),
                                    styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
                probe.isReleasedWhenClosed = false
                probe.ignoresMouseEvents = true
                probe.orderFrontRegardless()
                defer { probe.orderOut(nil); probe.close() }
                meta["textInventory"] = try await LayoutProbe().textInventory(view,probe,dark,bytes,scratch,stem)
            }
            let acted = index < actions.count &&
                press(appLocalized(actions[index]),sample:stem,rep:rep,host:host,panel:panel)
            meta["pressed"] = acted
            try JSONSerialization.data(withJSONObject:meta,options:[.prettyPrinted,.sortedKeys])
                .write(to:output.appendingPathComponent(stem+".json"),options:.withoutOverwriting)
            if !acted { break }
        }
    }

    @MainActor private func load(_ part: String, base: URL, chat: AgentChatModel) throws {
        let package = base.appendingPathComponent(UUID().uuidString+".dogscproject",isDirectory:true)
        let ai = package.appendingPathComponent("AI",isDirectory:true)
        let workspace = AgentBridgeServer.workspace(for:"conversation",in:ai)
        try FileManager.default.createDirectory(at:workspace,withIntermediateDirectories:true)
        let paths = try artwork(workspace)
        let note = workspace.appendingPathComponent("note.txt")
        try Data("example".utf8).write(to:note,options:.withoutOverwriting)
        let turn = UUID()
        let user = AgentChatModel.Message(role:.user,text:"Test")
        var records = [user]
        switch part {
        case "messages":
            let image = AgentChatModel.Attachment(kind:.image,path:paths[0],name:"shot-0.png")
            let file = AgentChatModel.Attachment(kind:.text,path:note.path,name:"note.txt",byteSize:7,lineCount:1)
            records = [.init(role:.user,text:"1\n2\n3\n4\n5\n6",attachments:[image,file]),
                       .init(role:.assistant,text:"**Test** [note](note.txt)",meta:"Fixture · 3 s")]
        case "error":
            let value = Array(repeating:"Temporary fixture",count:22).joined(separator:"\n")
            records.append(.init(role:.error,text:"Test response",action:.switchProvider,detail:value))
        default:
            let reviews: [AgentChatModel.Step] = [
                .init(title:"Test A",detail:"0:01–0:09",time:1.25,images:paths,method:"canvas.snapshot",completedAfter:2.5),
                .init(title:"Test B",detail:"0:02–0:04",images:[paths[1]],method:"canvas.review",frameCount:3,
                      firstFrame:2,lastFrame:4,completedAfter:5.1),
                .init(title:"Test C",detail:"0:00–0:03",images:[paths[3]],method:"canvas.review",frameCount:4,
                      firstFrame:0,lastFrame:3,completedAfter:8),
                .init(title:"Test D",time:3,done:false,method:"zoom.add",completedAfter:10)]
            records.append(.init(role:.steps,text:"",steps:reviews,turn:turn))
            records.append(.init(role:.result,text:"Test result",changes:[.init(label:"Items",value:"2")],turn:turn))
        }
        try JSONEncoder().encode(records).write(to:ai.appendingPathComponent("conversation.json"),options:.withoutOverwriting)
        AgentBridgeServer.shared.projectPackageURL = { package }
        chat.loadConversation()
        guard chat.messages == records, !chat.isRunning else { throw XCTSkip("Scratch history unavailable") }
    }

    @MainActor func testSyntheticHistory() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["GITHUB_ACTIONS"]=="true",
              let out = environment["DOGSC_UI_OUT"], out.hasPrefix("/") else {
            throw XCTSkip("Requires isolated disposable runner")
        }
        AgentCLI.invalidateCache()
        guard !["codex","claude","agy"].contains(where:{ AgentCLI.isInstalled($0) }) else {
            throw XCTSkip("Only a clean test process is eligible")
        }
        let fs = FileManager.default
        let temp = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fs.createDirectory(at:temp,withIntermediateDirectories:false)
        defer { try? fs.removeItem(at:temp) }
        let output = URL(fileURLWithPath:out,isDirectory:true).appendingPathComponent("history",isDirectory:true)
        try fs.createDirectory(at:output,withIntermediateDirectories:true)
        // Local failed status probe, exactly as in the isolated starting-points fixture.
        // Registration and search path are scoped to this process. A real CLI always skips the test.
        let initialPath = environment["PATH"] ?? ""
        let tool = temp.appendingPathComponent("claude")
        let inert = URL(fileURLWithPath:"/usr/bin/false")
        try fs.createSymbolicLink(at:tool,withDestinationURL:inert)
        setenv("PATH",initialPath+":"+temp.path,1)
        defer { setenv("PATH",initialPath,1); AgentCLI.invalidateCache() }
        AgentCLI.invalidateCache()
        let matches = AgentCLI.searchPath.split(separator:":").map { String($0)+"/claude" }
                       .filter { fs.isExecutableFile(atPath:$0) }
        guard matches == [tool.path], tool.resolvingSymlinksInPath()==inert.resolvingSymlinksInPath(),
              AgentCLI.isInstalled("claude"), !AgentCLI.isInstalled("codex"), !AgentCLI.isInstalled("agy") else {
            throw XCTSkip("Unavailable isolated status probe")
        }
        let app = NSApplication.shared
        let appearance = app.appearance
        let language = AppLanguagePreference(preferredLanguages:[AppLocalization.shared.locale.identifier])
        UserDefaults.standard.register(defaults:["agent.provider":"claude"])
        let chat = AgentChatModel.shared
        guard chat.messages.isEmpty, chat.provider == .claude, !chat.isRunning,
              AgentBridgeServer.shared.projectPackageURL()==nil else { throw XCTSkip("Expected empty test process") }
        defer {
            chat.closeProjectConversation()
            AgentBridgeServer.shared.projectPackageURL = { nil }
            app.appearance = appearance
            AppLocalization.shared.apply(language)
        }
        try await Task.sleep(nanoseconds:350_000_000)
        for language in [AppLanguagePreference.simplifiedChinese,.english] {
            AppLocalization.shared.apply(language)
            for dark in [false,true] {
                app.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
                let tag = (language == .english ? "en":"zh") + (dark ? "-dark-":"-light-")
                for (part,actions) in [("messages",["展开全文"]),("error",["查看详情"]),
                                       ("history",["操作记录","对照了原片画面"])] {
                    try load(part,base:temp,chat:chat)
                    try await printPanel(EditorAIInspector(),name:tag+part,size:CGSize(width:316,height:870),
                                         dark:dark,actions:actions,output:output)
                    XCTAssertFalse(chat.isRunning)
                    chat.closeProjectConversation()
                    AgentBridgeServer.shared.projectPackageURL = { nil }
                }
                let work = AgentTurnProgress()
                work.start(at:Date().addingTimeInterval(-8))
                work.record(.init(title:"Test B",method:"canvas.review",frameCount:3,firstFrame:2,lastFrame:4))
                work.record(.init(title:"Test C",method:"canvas.review",frameCount:4,firstFrame:0,lastFrame:3))
                try await printPanel(LiveActivityRow(work:work),name:tag+"live",size:CGSize(width:288,height:72),
                                     dark:dark,output:output)
                work.record(.init(title:"Test D",detail:"synthetic",done:false))
                try await printPanel(LiveActivityRow(work:work),name:tag+"failed",size:CGSize(width:288,height:72),
                                     dark:dark,output:output)
                work.reset()
            }
        }
    }
}
