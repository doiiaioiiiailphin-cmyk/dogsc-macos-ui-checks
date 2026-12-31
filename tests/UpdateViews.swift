// Feed offline fixture pages to the unmodified update card. No updater or
// network service is started. Only the test panel's view is rendered.
import AppKit
import SwiftUI
import XCTest
@testable import DogSCApp

final class UpdateViews: XCTestCase {
    @MainActor
    func testUpdatePages() async throws {
        let folder = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["DOGSC_UI_OUT"]))
        let app = NSApplication.shared
        let old = app.appearance
        let language = AppLanguageSettings.shared.selection
        defer { app.appearance = old; _ = AppLocalization.shared.apply(language) }
        _ = AppLocalization.shared.apply(.simplifiedChinese)
        let version = "DogSC 0.4.4 → 0.4.5"
        let notes = "### DogSC\n- 新建项目\n- 项目库"
        let cancel = UpdateDialog.Action("取消") {}
        let ok = UpdateDialog.Action("好") {}
        let later = UpdateDialog.Action("稍后") {}
        let update = UpdateDialog.Action("立即更新") {}
        let pages: [(String, UpdateDialog.Page, Double?)] = [
            ("busy", .init(title: "正在检查更新…", secondary: cancel, stage: .checking), nil),
            ("new", .init(title: "发现新版本", version: version, notes: notes, secondary: later, primary: update, stage: .offer), nil),
            ("long", .init(title: "发现新版本", version: version, notes: Array(repeating: notes, count: 4).joined(separator: "\n"), secondary: later, primary: update, stage: .offer), nil),
            ("link", .init(title: "发现新版本", version: version, notesLink: URL(string: "https://github.com/laogou717/dogsc/releases"), secondary: later, primary: update, stage: .offer), nil),
            ("download", .init(title: "正在下载更新", version: version, secondary: cancel, stage: .downloading), 0.37),
            ("preparing", .init(title: "正在准备安装", version: version, stage: .preparing), 0.52),
            ("waiting", .init(title: "等待当前任务完成后自动更新", version: version, stage: .waiting), nil),
            ("installing", .init(title: "正在安装更新", version: version, stage: .installing), nil),
            ("current", .init(title: "已是最新版本", primary: ok, stage: .complete), nil),
            ("error", .init(title: "更新提示", notes: "无法检查更新", primary: ok, stage: .failed), nil)
        ]
        for theme in ["light","dark"] {
            app.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
            let model = UpdateDialog()
            for (key, page, amount) in pages {
                model.show(page)
                model.progress = amount
                try await Task.sleep(for: .milliseconds(380))
                let window = try XCTUnwrap(app.windows.first { $0.identifier?.rawValue == "dogsc.update" })
                let view = try XCTUnwrap(window.contentView)
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: folder.appendingPathComponent("update-\(key)-\(theme).png"))
            }
            model.dismiss()
        }
    }
}
