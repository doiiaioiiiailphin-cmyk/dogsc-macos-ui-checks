import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

let bundle = "cn.laogou.dogsc"
let screenOK = CGPreflightScreenCaptureAccess()
let axOK = AXIsProcessTrusted()
let visible = NSScreen.screens.map { [$0.frame.width, $0.frame.height, $0.backingScaleFactor] }
var report: [String: Any] = ["display": visible, "screenCapture":screenOK, "accessibility":axOK,
                             "eventPosting": CGPreflightPostEventAccess()]
print("Displays",visible,"screen access",screenOK,"accessibility",axOK, "input",CGPreflightPostEventAccess())
if CommandLine.arguments.count < 2 { exit(0) }
let target = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func ax(_ element: AXUIElement, _ field: String) -> AnyObject? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, field as CFString, &value) == .success else { return nil }
    return value
}
var tree = [String]()
func inspect(_ element: AXUIElement, at depth: Int) {
    if depth > 25 || tree.count > 1200 { return }
    let pieces = ["AXRole","AXIdentifier","AXTitle","AXDescription"].compactMap { ax(element, $0) as? String }
    tree.append(String(repeating: "  ", count: depth)+pieces.joined(separator: " | "))
    let children = ax(element, "AXChildren") as? [AXUIElement] ?? []
    for child in children { inspect(child, at: depth + 1) }
}
var hits = [[String:Any]]()
for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
    guard app.executableURL?.lastPathComponent == "DogSC" else { continue }
    let pid = app.processIdentifier
    report["pid"] = Int(pid)
    report["didLaunch"] = app.isFinishedLaunching
    report["active"] = app.isActive
    if axOK {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 2)
        for w in ax(root, "AXWindows") as? [AXUIElement] ?? [] { inspect(w, at: 0) }
    }
    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] ?? []
    for row in rows {
        guard let owner = row["kCGWindowOwnerPID"] as? NSNumber, owner.int32Value == pid,
              let id = row["kCGWindowNumber"] as? NSNumber, let bounds = row["kCGWindowBounds"] as? [String:Any] else { continue }
        var entry:[String:Any] = ["id":id,"bounds":bounds,"level":row["kCGWindowLayer"] ?? 0]
        if screenOK && (bounds["Width"] as? Double ?? 0)>40 && (bounds["Height"] as? Double ?? 0)>16 {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x","-o","-l",id.stringValue,target.appendingPathComponent("window-\(id).png").path]
            try proc.run()
            proc.waitUntilExit()
            entry["status"] = proc.terminationStatus
        }
        hits.append(entry)
    }
}
report["windows"] = hits
report["accessibilityNodes"] = tree.count
let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys])
try data.write(to: target.appendingPathComponent("capabilities.json"))
try tree.joined(separator: "\n").write(to: target.appendingPathComponent("accessibility.txt"),atomically:true,encoding:.utf8)
print(String(decoding:data,as: UTF8.self))
if hits.isEmpty { exit(2) }
