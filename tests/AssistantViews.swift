// Test target only. All panels and controls are the original DogSC SwiftUI views.
// No prompts, conversation files, clipboard or network. No system-window capture.
import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import DogSCApp

final class AssistantViews: XCTestCase {
    @MainActor
    private func sample<V: View>(_ content: V, name: String, size: CGSize, dark: Bool,
                                 into folder: URL) async throws {
        let view = content
            .frame(width: size.width, height: size.height)
            .background(EditorTheme.panelSurface)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.locale, AppLocalization.shared.locale)
        let root = NSHostingView(rootView: view)
        let window = NSPanel(contentRect: NSRect(origin: CGPoint(x: 100, y: 120), size: size),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = root
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.close()
        }
        root.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 390_000_000)
        guard root.window === window, window.contentView === root else {
            XCTFail("Fixture view was replaced")
            return
        }
        root.layoutSubtreeIfNeeded()
        root.displayIfNeeded()
        let bounds = root.bounds
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: bounds))
        root.cacheDisplay(in: bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent(name + ".png"), options: .withoutOverwriting)

        var items = [[String:Any]]()
        var seen = Set<ObjectIdentifier>()
        let windowRect = window.convertToScreen(root.convert(bounds, to: nil))
        @MainActor func visit(_ element: NSObject, depth: Int) {
            guard depth < 18, items.count < 300, seen.insert(ObjectIdentifier(element)).inserted else { return }
            func attr(_ key: String) -> Any? {
                element.responds(to: NSSelectorFromString(key)) ? element.value(forKey: key) : nil
            }
            if let frame = (attr("accessibilityFrame") as? NSValue)?.rectValue {
                let box = [frame.minX - windowRect.minX, windowRect.maxY - frame.maxY, frame.width, frame.height]
                if box.allSatisfy({ $0.isFinite }) {
                    items.append(["class":String(describing:type(of:element)), "box":box,
                                  "label":attr("accessibilityLabel") as? String ?? "",
                                  "help":attr("accessibilityHelp") as? String ?? ""])
                }
            }
            for child in attr("accessibilityChildren") as? [NSObject] ?? [] {
                visit(child, depth:depth+1)
            }
        }
        visit(root, depth:0)
        var meta:[String:Any] = ["accessibility":items, "theme":dark ? "dark":"light",
                                "locale":AppLocalization.shared.locale.identifier,
                                "size":[size.width,size.height]]
        if #available(macOS 15.0,*), let scratchPath=ProcessInfo.processInfo.environment["CONTROL_PRINT_DIR"],
           scratchPath.hasPrefix("/") {
            let scratch=URL(fileURLWithPath:scratchPath,isDirectory:true)
            meta["textInventory"] = try await LayoutProbe().textInventory(view,window,dark,png,scratch,name)
        }
        try JSONSerialization.data(withJSONObject:meta, options:[.prettyPrinted,.sortedKeys])
            .write(to:folder.appendingPathComponent(name + ".json"), options:.withoutOverwriting)
    }

    @MainActor
    func testOfflineStartingPoints() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", let root = env["DOGSC_UI_OUT"] else {
            throw XCTSkip("Only for a fresh, isolated GitHub test runner")
        }
        let candidates = ["codex", "claude", "agy"]
        AgentCLI.invalidateCache()
        guard !candidates.contains(where: { AgentCLI.isInstalled($0) }) else {
            throw XCTSkip("Installed tool detected. Leave the runner untouched.")
        }
        let manager = FileManager.default
        let output = URL(fileURLWithPath:root, isDirectory:true).appendingPathComponent("assistant", isDirectory:true)
        try manager.createDirectory(at:output, withIntermediateDirectories:true)
        let app = NSApplication.shared
        let appearance = app.appearance
        let initial = AppLanguagePreference(preferredLanguages:[AppLocalization.shared.locale.identifier])
        defer {
            app.appearance = appearance
            AppLocalization.shared.apply(initial)
        }
        // Bootstrap the original view's empty state without invoking a provider.
        // /usr/bin/false has no input, outputs nothing and immediately exits.
        let originalPath = env["PATH"] ?? ""
        let testDir = manager.temporaryDirectory.appendingPathComponent("dogsc-qa-" + UUID().uuidString, isDirectory:true)
        try manager.createDirectory(at:testDir, withIntermediateDirectories:false)
        let link = testDir.appendingPathComponent("claude")
        let localFalse = URL(fileURLWithPath:"/usr/bin/false")
        defer {
            setenv("PATH", originalPath, 1)
            AgentCLI.invalidateCache()
            try? manager.removeItem(at:link)
            try? manager.removeItem(at:testDir)
        }
        try manager.createSymbolicLink(at:link, withDestinationURL:localFalse)
        setenv("PATH", originalPath + ":" + testDir.path, 1)
        AgentCLI.invalidateCache()
        let found = AgentCLI.searchPath.split(separator:":").map { String($0) + "/claude" }
            .filter { manager.isExecutableFile(atPath:$0) }
        guard found == [link.path], link.resolvingSymlinksInPath() == localFalse.resolvingSymlinksInPath(),
              !AgentCLI.isInstalled("codex"), !AgentCLI.isInstalled("agy"),
              AgentCLI.isInstalled("claude") else { throw XCTSkip("No isolated status probe") }
        // Registration defaults exist only for this test process.
        UserDefaults.standard.register(defaults:["agent.provider":"claude"])
        let chat = AgentChatModel.shared
        guard chat.provider == .claude, chat.messages.isEmpty, !chat.isRunning else {
            throw XCTSkip("Only a new, disconnected test conversation is eligible")
        }
        try await Task.sleep(nanoseconds: 350_000_000)
        let languages: [AppLanguagePreference] = [.simplifiedChinese,.english]
        for language in languages {
            AppLocalization.shared.apply(language)
            for dark in [false,true] {
                app.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                let tag = (language == .english ? "en" : "zh") + (dark ? "-dark" : "-light")
                let sizes = [CGSize(width:316,height:596), CGSize(width:250,height:420),
                    CGSize(width:450,height:740), CGSize(width:270,height:680), CGSize(width:300,height:680),
                    CGSize(width:340,height:680), CGSize(width:380,height:680)]
                for size in sizes {
                    try await sample(EditorAIInspector(), name:tag + "-empty-" + String(Int(size.width)),
                                     size:size, dark:dark, into:output)
                }
                let context = language == .english ? ["Duration 0:18","2 subtitles"] : ["时长 0:18","2 条字幕"]
                let initial = AssistantStartingPoints(context:context, send:{ _,_ in XCTFail("Unexpected action") })
                try await sample(initial, name:tag + "-suggestions", size:CGSize(width:316,height:450),
                                 dark:dark, into:output)
                for width in [250,270,300,350,400] {
                    try await sample(initial, name:tag + "-suggestions-" + String(width),
                        size:CGSize(width:CGFloat(width),height:570), dark:dark, into:output)
                }
                XCTAssertTrue(chat.messages.isEmpty)
                XCTAssertFalse(chat.isRunning)
            }
        }
    }
}
