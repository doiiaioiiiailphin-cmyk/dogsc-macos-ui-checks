import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

typealias Map = [String:Any]
guard CommandLine.arguments.count == 3, CGPreflightScreenCaptureAccess(),
      AXIsProcessTrusted(), CGPreflightPostEventAccess() else { exit(77) }
let out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let spec = URL(fileURLWithPath:CommandLine.arguments[2])
try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
guard let steps = try JSONSerialization.jsonObject(with:Data(contentsOf:spec)) as? [Map],
      let dog = NSRunningApplication.runningApplications(withBundleIdentifier:"cn.laogou.dogsc").first(where: {
          $0.executableURL?.lastPathComponent == "DogSC"
      }) else { exit(2) }
let pid = dog.processIdentifier
let app = AXUIElementCreateApplication(pid)
let deep = ProcessInfo.processInfo.environment["DEEP"] == "1" &&
    ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
var detailRows = [Map]()
var sweepSeen = Set<String>()
var transitions = [Map]()
var actionNumber = 0
let wide = ProcessInfo.processInfo.environment["WIDE"] == "1"
let cacheURL = out.deletingLastPathComponent().appendingPathComponent("sweep-seen.json")
if deep, let data = try? Data(contentsOf:cacheURL), let keys = try? JSONDecoder().decode([String].self, from:data) {
    sweepSeen.formUnion(keys)
}
AXUIElementSetMessagingTimeout(app, 1.0)
func ax(_ e:AXUIElement, _ key:String) -> AnyObject? {
    var value:CFTypeRef?
    if AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success { return value }
    return nil
}
func box(_ e:AXUIElement) -> CGRect {
    guard let p = ax(e,"AXPosition"), let s = ax(e,"AXSize"),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return .zero }
    var pt = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue,.cgPoint,&pt), AXValueGetValue(s as! AXValue,.cgSize,&size),
          pt.x.isFinite,pt.y.isFinite,size.width.isFinite,size.height.isFinite else { return .zero }
    return CGRect(origin:pt,size:size)
}
func coords(_ r:CGRect) -> [Int] { [r.minX,r.minY,r.width,r.height].map { Int($0.rounded()) } }
func ownedWindows() -> [Map] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [Map] ?? []
    return list.compactMap { row in
        guard let owner = row["kCGWindowOwnerPID"] as? NSNumber, owner.int32Value == pid,
              let id = row["kCGWindowNumber"] as? NSNumber, let b = row["kCGWindowBounds"] as? Map,
              let x = b["X"] as? Int, let y = b["Y"] as? Int, let w = b["Width"] as? Int,
              let h = b["Height"] as? Int, w > 10, h > 10 else { return nil }
        return ["id":id,"box":[x,y,w,h],"level":row["kCGWindowLayer"] ?? 0,"name":row["kCGWindowName"] ?? ""]
    }
}
struct Node {
    let element: AXUIElement
    let depth: Int
    let role: String
    let id: String
    let labels: [String]
    let rect: CGRect
    let enabled: Bool
    let selected: Bool
    var line: String {
        let state = (enabled ? "" : " [disabled]") + (selected ? " [selected]" : "")
        let meta = ([role,id]+labels).filter { !$0.isEmpty }.joined(separator:" | ")
        return String(repeating:"  ",count:depth)+meta+state+" "+String(describing:coords(rect))
    }
    func matches(_ label: String) -> Bool { id == label || labels.contains(label) }
}
func tree(_ window: String? = nil) -> [Node] {
    var result = [Node]()
    if deep { detailRows.removeAll(keepingCapacity:true) }
    func inspect(_ e:AXUIElement,_ depth:Int) {
        guard depth <= 40, result.count < 4000 else { return }
        if deep {
            let fields = ["AXRole","AXIdentifier","AXTitle","AXDescription","AXValue","AXHelp","AXPosition","AXSize","AXEnabled","AXSelected","AXFocused","AXExpanded","AXMinValue","AXMaxValue","AXChildren"]
            var values:CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e,fields as CFArray,[],&values) == .success,
                  let v = values as? [AnyObject],v.count == fields.count else {return}
            let role = v[0] as? String ?? "?"
            guard role != "AXSecureTextField" else {return}
            var pt = CGPoint.zero, size = CGSize.zero
            if CFGetTypeID(v[6]) == AXValueGetTypeID(),CFGetTypeID(v[7]) == AXValueGetTypeID() {
                _ = AXValueGetValue(v[6] as! AXValue,.cgPoint,&pt)
                _ = AXValueGetValue(v[7] as! AXValue,.cgSize,&size)
            }
            guard pt.x.isFinite,pt.y.isFinite,size.width.isFinite,size.height.isFinite else {return}
            let r = CGRect(origin:pt,size:size)
            var rec:Map = ["idx":result.count,"depth":depth,"frame":coords(r),"role":role]
            var labels = [String]()
            for i in [1,2,3,4,5,8,9,10,11,12,13] {
                if let s = v[i] as? String, !s.isEmpty {rec[fields[i]] = cleanText(s)}
                else if let number = v[i] as? NSNumber, number.doubleValue.isFinite {rec[fields[i]]=number}
                if (2...5).contains(i),let val=rec[fields[i]] {
                    let label=String(describing:val).replacingOccurrences(of:"\n",with:"\\n")
                    if !labels.contains(label) { labels.append(label) }
                }
            }
            let n = Node(element:e,depth:depth,role:role,id:v[1] as? String ?? "",labels:labels,rect:r,
                         enabled:(v[8] as? Bool) ?? true,selected:(v[9] as? Bool) ?? false)
            if depth == 0, let window = window, !n.matches(window) { return }
            rec["labels"]=labels
            rec["enabled"]=n.enabled
            rec["selected"]=n.selected
            result.append(n)
            detailRows.append(rec)
            for child in v[14] as? [AXUIElement] ?? [] { inspect(child,depth+1) }
            return
        }
        let role = ax(e,"AXRole") as? String ?? "?"
        let id = ax(e,"AXIdentifier") as? String ?? ""
        var labels = [String]()
        for field in ["AXTitle","AXDescription","AXValue","AXHelp"] where role != "AXSecureTextField" {
            let item = ax(e,field)
            if let raw = (item as? String) ?? (item as? NSNumber)?.stringValue, !raw.isEmpty {
                let s = String(raw.prefix(300)).replacingOccurrences(of:"\n",with:"\\n")
                if !labels.contains(s) { labels.append(s) }
            }
        }
        let n = Node(element:e,depth:depth,role:role,id:id,labels:labels,rect:box(e),
                     enabled:(ax(e,"AXEnabled") as? Bool) ?? true,selected:(ax(e,"AXSelected") as? Bool) ?? false)
        if depth == 0, let window = window, !n.matches(window) { return }
        result.append(n)
        for child in ax(e,"AXChildren") as? [AXUIElement] ?? [] { inspect(child,depth+1) }
    }
    for w in ax(app,"AXWindows") as? [AXUIElement] ?? [] { inspect(w,0) }
    return result
}
func pause(_ ms:Int) { Thread.sleep(forTimeInterval:Double(min(30000,max(0,ms)))/1000) }
func write(_ obj:Any,_ name:String) throws {
    try JSONSerialization.data(withJSONObject:obj,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent(name),options:.atomic)
}
// Record the public accessibility values of the same application and fixture
// as the screenshot. No system-wide searches or input device access.
func cleanText(_ text: String) -> String {
    return String(text.prefix(300)).replacingOccurrences(of:"\u{0000}",with:"")
}
func rgbComponents(_ v: Any) -> [Double]? {
    guard CFGetTypeID(v as CFTypeRef) == CGColor.typeID else { return nil }
    let cg = v as! CGColor
    guard let space=CGColorSpace(name:CGColorSpace.sRGB),
          let rgb = cg.converted(to:space,intent:.relativeColorimetric,options:nil),
          let c = rgb.components, c.count == 4 else {return nil}
    return c.map {Double($0)}
}
func textStyle(_ node: Node) -> Map {
    guard ["AXStaticText","AXHeading","AXTextField","AXTextArea","AXButton","AXCheckBox"].contains(node.role)
        else {return [:]}
    if let count=ax(node.element,"AXNumberOfCharacters") as? NSNumber,count.intValue==0 {return [:]}
    var interval=CFRange(location:0,length:1)
    guard let span=AXValueCreate(.cfRange, &interval) else {return [:]}
    var answer:CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(node.element,"AXAttributedStringForRange" as CFString,
                span,&answer) == .success, let str=answer as? NSAttributedString, str.length>0 else {return [:]}
    var data=Map()
    let attrs=str.attributes(at:0,effectiveRange:nil)
    for (key,value) in attrs {
        if key.rawValue == "AXFont", let info=value as? [String:Any] {
            var fields=Map()
            for (k,val) in info {
                if let s=val as? String {fields[k]=cleanText(s)}
                if let n=val as? NSNumber, n.doubleValue.isFinite {fields[k]=n}
            }
            if !fields.isEmpty {data["font"]=fields}
        } else if let f=value as? NSFont {
            data["font"]=["name":f.fontName,"points":f.pointSize,"ascender":f.ascender,
                "descender":f.descender,"xHeight":f.xHeight,"capHeight":f.capHeight]
        } else if ["AXForegroundColor","AXBackgroundColor"].contains(key.rawValue),
                  let c=rgbComponents(value) {data[key.rawValue]=c}
    }
    return data
}
func parameters(_ nodes:[Node], _ windows:[Map]) -> Map {
    let keys=["AXSubrole","AXTitle","AXDescription","AXHelp","AXValue","AXValueDescription",
              "AXIdentifier","AXMinValue","AXMaxValue","AXOrientation","AXSelected","AXFocused",
              "AXExpanded","AXEnabled","AXHidden","AXPlaceholderValue","AXRequired","AXPosition","AXSize"]
    var parents=[Int:Int]()
    var records=[Map]()
    for (idx,n) in nodes.enumerated() {
        var sourcePID:pid_t=0
        guard AXUIElementGetPid(n.element,&sourcePID) == .success,sourcePID==pid else{continue}
        let parent=parents[n.depth-1] ?? -1
        parents[n.depth]=idx
        var row:Map=["idx":idx,"parent":parent,"depth":n.depth,"role":n.role,
                     "frame":[n.rect.minX,n.rect.minY,n.rect.width,n.rect.height],
                     "enabled":n.enabled,"selected":n.selected]
        if !n.id.isEmpty {row["identifier"]=n.id}
        if n.role != "AXSecureTextField" {
            var values:CFArray?
            if AXUIElementCopyMultipleAttributeValues(n.element,keys as CFArray,[],&values) == .success,
               let values=values as? [AnyObject] {
                for (key,obj) in zip(keys,values) {
                    if let raw=obj as? String, !raw.isEmpty {row[key]=cleanText(raw)}
                    else if let raw=obj as? NSNumber,raw.doubleValue.isFinite {row[key]=raw}
                }
            }
            if !n.labels.isEmpty {row["labels"]=n.labels}
            var names:CFArray?
            if AXUIElementCopyActionNames(n.element,&names) == .success,let names=names as? [String],
               !names.isEmpty {row["actions"]=names}
            let style=textStyle(n)
            if !style.isEmpty {row["typeStyle"]=style}
        }
        records.append(row)
    }
    let env=ProcessInfo.processInfo.environment
    let theme=env["THEME"]=="dark" ? "dark" : "light"
    let lang=env["SCENE"]?.hasSuffix("-english")==true ? "en" : "zh-Hans"
    return ["schema":1,"windows":windows,"theme":theme,"locale":lang,"controls":records,
            "units":"points, top-left display origin","scale":NSScreen.main?.backingScaleFactor ?? 1]
}
func saveShot(_ name:String) throws -> Map {
    guard name.range(of:"^[a-z0-9-]{1,100}$",options:.regularExpression) != nil else { exit(3) }
    var rows = ownedWindows()
    for i in rows.indices {
        guard let id = rows[i]["id"] as? NSNumber else { continue }
        let batch = ProcessInfo.processInfo.environment["BATCH"] == "1"
        let width = (rows[i]["box"] as? [Int])?[2] ?? 0
        let format = batch && !deep && width > 1200 ? "jpg" : "png"
        let file = "\(name)-\(id).\(format)"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
        proc.arguments = ["-x","-o","-t",format,"-l",id.stringValue,out.appendingPathComponent(file).path]
        try proc.run()
        proc.waitUntilExit()
        rows[i]["status"] = proc.terminationStatus
        if proc.terminationStatus == 0 { rows[i]["file"] = file }
    }
    let nodes = tree()
    if deep {
        try collectStates(name,nodes,rows)
    } else if ProcessInfo.processInfo.environment["BATCH"] != "1" {
        try write(parameters(nodes,rows),name+".controls.json")
    }
    try nodes.map(\.line).joined(separator:"\n").write(to:out.appendingPathComponent(name+".txt"),atomically:true,encoding:.utf8)
    let metadata:Map = ["windows":rows,"nodes":nodes.count,"active":dog.isActive]
    try write(metadata,name+".json")
    return ["shot":name,"windows":rows.count,"nodes":nodes.count]
}
func hit(_ p:CGPoint) -> Bool {
    guard dog.isActive, !dog.isTerminated else { return false }
    var hit: AXUIElement?, owner:pid_t = 0
    if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&hit) == .success,
       let h = hit, AXUIElementGetPid(h,&owner) == .success { return owner == pid }
    return false
}
// Use only DogSC-owned window numbers. Keep full screenshots for settled
// states, small lossless regions for the intermediate interaction samples.
func targetWindow(_ p:CGPoint,_ wins:[Map])->(NSNumber,CGRect)? {
    for w in wins {
        guard let b=w["box"] as? [Int],let id=w["id"] as? NSNumber, (w["level"] as? NSNumber)?.intValue != 103 else {continue}
        let rect=CGRect(x:b[0],y:b[1],width:b[2],height:b[3])
        if rect.contains(p) { return (id,rect) }
    }
    return nil
}
let popupPass = ProcessInfo.processInfo.environment["POPUPS"] == "1"
func recordFrame(_ stem:String,_ phase:String,_ rect:CGRect,_ at:CGPoint,idx:Int = -1) {
    let surfaces=ownedWindows()
    guard deep, dog.isActive, !dog.isTerminated, let (id,frame)=targetWindow(at,surfaces) else {return}
    let area=rect.insetBy(dx:-4,dy:-4).intersection(frame).integral
    guard area.width>3,area.height>3,area.width<2400,area.height<1500 else {return}
    let scratch=out.appendingPathComponent("sample.tmp.png")
    let proc=Process()
    proc.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
    proc.arguments=["-x","-o","-t","png","-l",id.stringValue,scratch.path]
    do {
        try proc.run();proc.waitUntilExit()
        defer {try? FileManager.default.removeItem(at:scratch)}
        guard proc.terminationStatus == 0,let src=CGImageSourceCreateWithURL(scratch as CFURL,nil),
              let image=CGImageSourceCreateImageAtIndex(src,0,nil) else { return }
        // A sheet or popover captured with -l can include the entire owning
        // window. Locate that surface in the same DogSC PID before cropping.
        var basis=frame
        if CGFloat(image.width) != frame.width || CGFloat(image.height) != frame.height {
            for item in surfaces {
                guard let b=item["box"] as? [Int], b[2]==image.width, b[3]==image.height else {continue}
                let candidate=CGRect(x:b[0],y:b[1],width:b[2],height:b[3])
                if candidate.contains(area) { basis=candidate;break }
            }
        }
        let sx=CGFloat(image.width)/basis.width,sy=CGFloat(image.height)/basis.height
        guard abs(sx-sy)<0.01 && (abs(sx-1)<0.01 || abs(sx-2)<0.01) else {return}
        let relative=area.offsetBy(dx:-basis.minX,dy:-basis.minY)
        guard let sample=image.cropping(to:relative.applying(CGAffineTransform(scaleX:sx,y:sy))),
              let data=NSBitmapImageRep(cgImage:sample).representation(using:.png, properties:[:]) else {return}
        let file="state-\(stem)-\(phase).png"
        try data.write(to:out.appendingPathComponent(file))
        transitions.append(["step":actionNumber,"file":file,"idx":idx,"phase":phase,"basis":coords(basis),"box":coords(area),"target":coords(rect)])
    } catch {print("sample unavailable",stem)}
}
func collectStates(_ name:String,_ nodes:[Node],_ windows:[Map]) throws {
    let relevant=Set(["AXButton","AXRadioButton","AXMenuButton","AXCheckBox","AXPopUpButton","AXSwitch","AXSlider","AXTextField","AXComboBox","AXDisclosureTriangle","AXLink","AXColorWell","AXIncrementor"])
    let snapshot=detailRows
    var records=snapshot
    var work=[(Int,Node,String)]()
    let top=windows.first(where:{($0["level"] as? NSNumber)?.intValue != 103})?["id"] as? NSNumber
    for (index,n) in nodes.enumerated() where n.rect.width>2 && n.rect.height>2 {
        let p=CGPoint(x:n.rect.midX,y:n.rect.midY)
        guard let (id,frame)=targetWindow(p,windows),id==top,frame.intersection(n.rect).width >= n.rect.width*0.8 else {continue}
        let base=n.id.isEmpty ? (n.labels.first ?? "") : n.id
        let link=base.replacingOccurrences(of:"[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}",with:"#",options:.regularExpression)
        let state=(n.selected ? "on":"off") + (n.enabled ? "":"disabled")
        let signature="\(n.role)|\(link)|\(state)|\(Int(n.rect.width))x\(Int(n.rect.height))"
        if !base.isEmpty && sweepSeen.insert("font:"+signature).inserted {
            let style=textStyle(n)
            if !style.isEmpty { records[index]["typeStyle"]=style }
        }
        guard n.enabled, !base.isEmpty, (relevant.contains(n.role) || (n.role=="AXUnknown" && !n.id.isEmpty)),
              n.rect.width<700,n.rect.height<230, !sweepSeen.contains(signature) else {continue}
        work.append((index,n,signature))
    }
    try write(["windows":windows,"controls":records],name+".controls.json")
    if wide {
        let sheet = out.lastPathComponent == "library-scroll"
        // Only sample actually exposed rows. SwiftUI can return offscreen
        // buttons whose centres lie on the sheet background or footer.
        if !sheet {
            // A collapsed timeline may cover controls returned by AX.
            // Only sweep nodes within the exposed inspector viewport.
            let keys=Set(["按下缩放","点击颜色：跟随光标主题","预设颜色：绿色","预设颜色：橙色",
                          "更多剪辑操作","剪辑","显示光标","按下反馈","删除动效","选择ink",
                          "蒙版内取景","画面提前 1 帧","画面延后 1 帧","景深方向",
                          "深色网格","平滑","涟漪扩散","贴图入场方式","贴图退场方式",
                          "淡入","上浮","弹出","打字","显示第二语言"])
            let ceiling:CGFloat = out.lastPathComponent == "editor-mixed-pickers" ? 559 : 707
            work=work.filter { item in
                let n=item.1
                return n.rect.minX>1580 && n.rect.minY>120 && n.rect.maxY<ceiling &&
                       n.labels.contains(where:{keys.contains($0)})
            }
        }
        else if !name.hasPrefix("scroll-") { work.removeAll() }
        else if let b=windows.first(where:{ ($0["box"] as? [Int])?[2] == 711 })?["box"] as? [Int] {
            work = work.filter { item in
                let r=item.1.rect
                return abs(r.width-50)<2 && abs(r.height-46)<2 &&
                       r.minY >= CGFloat(b[1]+189) && r.maxY <= CGFloat(b[1]+393)
            }
        } else { work.removeAll() }
    }
    if popupPass && windows.filter({ ($0["level"] as? NSNumber)?.intValue != 103 }).count<2 {
        try write(transitions,"interactions.json")
        return
    }
    for (index,n,sig) in work {
        if sweepSeen.contains(sig) {continue}
        let p=CGPoint(x:n.rect.midX,y:n.rect.midY)
        guard hit(p),targetWindow(p,ownedWindows())?.0==top else {continue}
        CGWarpMouseCursorPosition(p)
        guard mouse(p,"move")=="ok" else {continue}
        pause(210)
        let count=transitions.count
        recordFrame("\(name)-\(index)","hover",n.rect,p,idx:index)
        if transitions.count>count {sweepSeen.insert(sig)}
    }
    try write(transitions,"interactions.json")
    try JSONEncoder().encode(Array(sweepSeen)).write(to:cacheURL)
}
func mouse(_ p:CGPoint, _ method:String, _ delta:Int32 = 0) -> String {
    guard hit(p) else { return "not-owned-or-inactive" }
    let src = CGEventSource(stateID:.hidSystemState)
    func point(_ type:CGEventType,_ count:Int64=0) {
        let e = CGEvent(mouseEventSource:src,mouseType:type,mouseCursorPosition:p,mouseButton:method=="right" ? .right : .left)
        e?.flags = []
        if count > 0 { e?.setIntegerValueField(.mouseEventClickState,value:count) }
        e?.post(tap:.cghidEventTap)
    }
    point(.mouseMoved)
    if method == "move" { return "ok" }
    pause(70)
    guard hit(p) else { return "not-owned-after-move" }
    if method == "scroll" {
        let event = CGEvent(scrollWheelEvent2Source:src,units:.pixel,wheelCount:1,wheel1:delta,wheel2:0,wheel3:0)
        event?.location = p
        event?.flags = []
        event?.post(tap:.cghidEventTap)
    } else {
        let right = method == "right"
        for count in 1...(method == "double" ? 2 : 1) {
            point(right ? .rightMouseDown : .leftMouseDown,Int64(count))
            if deep && method=="click" {
                pause(100)
                let rx:CGFloat = wide ? 430 : 115
                let ry:CGFloat = wide ? 120 : 32
                recordFrame("step-\(actionNumber)","pressed",CGRect(x:p.x-rx,y:p.y-ry,width:2*rx,height:2*ry),p)
            } else { pause(50) }
            point(right ? .rightMouseUp : .leftMouseUp,Int64(count))
            pause(35)
        }
    }
    return "ok"
}
let keys:[String:CGKeyCode] = ["0":29,"1":18,"2":19,"3":20,"4":21,"5":23,"6":22,"7":26,"8":28,"9":25,
    ",":43,".":47,"/":44,"esc":53,"return":36,"tab":48,"space":49,"down":125,"up":126,"left":123,"right":124,"n":45,"delete":51,
    "z":6,"a":0,"e":14,"s":1,"w":13,"i":34,"b":11,"f":3,"d":2,"g":5,"l":37,"t":17,"r":15,"k":40]
func key(_ token:String) -> String {
    var fields = token.components(separatedBy:"+")
    guard let base = fields.popLast(), let code = keys[base], dog.isActive else { return "key-unavailable" }
    var flags = CGEventFlags()
    for field in fields {
        switch field {
        case "cmd":flags.insert(.maskCommand)
        case "shift":flags.insert(.maskShift)
        case "alt":flags.insert(.maskAlternate)
        case "ctrl":flags.insert(.maskControl)
        default:return "unknown-modifier"
        }
    }
    for down in [true,false] {
        let event = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
        event?.flags = flags
        event?.postToPid(pid)
        pause(50)
    }
    return "ok"
}
// The two semantic timeline drills operate only on their disposable fixture.
// Route the gesture through the same macOS path as the working mouse() checks.
func fixtureGesture(_ step:Map) -> String {
    let ident = "cn.laogou.dogsc.editor-window"
    let title = "DogSC Fixture — DogSC"
    guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
          dog.isActive, !dog.isTerminated, step["window"] as? String == ident,
          let windows = ax(app,"AXWindows") as? [AXUIElement],
          let win = windows.first(where:{
              ax($0,"AXIdentifier") as? String == ident && ax($0,"AXTitle") as? String == title
          }) else { return "gesture-not-fixture" }
    let frame = box(win)
    var owner:pid_t = 0
    guard frame.width > 1, frame.height > 1, AXUIElementGetPid(win,&owner) == .success,
          owner == pid else { return "gesture-invalid-window" }
    let dragging = step["drag"] != nil
    guard let points = step[dragging ? "drag" : "click"] as? [Int],
          points.count == (dragging ? 4 : 2) else { return "gesture-coordinates" }
    let from = CGPoint(x:frame.minX + CGFloat(points[0]), y:frame.minY + CGFloat(points[1]))
    let to = dragging ? CGPoint(x:frame.minX + CGFloat(points[2]), y:frame.minY + CGFloat(points[3])) : from
    guard frame.contains(from),frame.contains(to) else { return "gesture-outside-window" }
    // A same-title secondary panel, a replacement application instance or a
    // window resized between steps must never inherit an active gesture.
    let boxes = ownedWindows().filter {
        $0["box"] as? [Int] == coords(frame) && $0["name"] as? String == title &&
        ($0["level"] as? NSNumber)?.intValue == 0
    }
    guard boxes.count == 1, let id = boxes[0]["id"] as? NSNumber,
          id.intValue > 0, dog.processIdentifier == pid,
          dog.bundleIdentifier == "cn.laogou.dogsc",
          dog.executableURL?.lastPathComponent == "DogSC" else { return "gesture-no-unique-window" }
    var flags = CGEventFlags()
    guard let modifiers = (step["flags"] ?? [String]()) as? [String] else { return "gesture-flags" }
    for modifier in modifiers {
        switch modifier {
        case "option": flags.insert(.maskAlternate)
        case "shift": flags.insert(.maskShift)
        case "command": flags.insert(.maskCommand)
        default:return "gesture-flags"
        }
    }
    func live(_ p:CGPoint) -> Bool {
        var currentOwner:pid_t = 0
        guard dog.isActive, !dog.isTerminated, frame.contains(p),
              AXUIElementGetPid(win,&currentOwner) == .success, currentOwner == pid,
              box(win) == frame, ax(win,"AXIdentifier") as? String == ident,
              ax(win,"AXTitle") as? String == title, hit(p) else { return false }
        let front = ownedWindows().first { row in
            guard let b = row["box"] as? [Int], b.count == 4 else { return false }
            return CGRect(x:b[0],y:b[1],width:b[2],height:b[3]).contains(p)
        }
        return front?["box"] as? [Int] == coords(frame) && front?["name"] as? String == title &&
            (front?["id"] as? NSNumber)?.intValue == id.intValue
    }
    let src = CGEventSource(stateID:.hidSystemState)
    func pointer(_ kind:CGEventType, _ p:CGPoint, _ prev:CGPoint? = nil) -> CGEvent? {
        guard let event = CGEvent(mouseEventSource:src,mouseType:kind,
                                  mouseCursorPosition:p,mouseButton:.left) else { return nil }
        if kind != .mouseMoved { event.setIntegerValueField(.mouseEventClickState,value:1) }
        event.flags = flags
        if let prev {
            event.setIntegerValueField(.mouseEventDeltaX,value:Int64((p.x-prev.x).rounded()))
            event.setIntegerValueField(.mouseEventDeltaY,value:Int64((p.y-prev.y).rounded()))
        }
        return event
    }
    guard live(from),live(to),let moved = pointer(.mouseMoved,from),
          let release = pointer(.leftMouseUp,from) else { return "gesture-unavailable" }
    moved.post(tap:.cghidEventTap)
    pause(80)
    guard live(from),let down = pointer(.leftMouseDown,from) else { return "gesture-lost-before-down" }
    var last = from
    down.post(tap:.cghidEventTap)
    defer {
        let up = pointer(.leftMouseUp,last) ?? release
        if live(last) { up.post(tap:.cghidEventTap) }
        else if !dog.isTerminated { up.postToPid(pid) }
        pause(70)
    }
    pause(80)
    if dragging {
        for index in 1...12 {
            let t = CGFloat(index) / 12
            let current = CGPoint(x:from.x + (to.x-from.x)*t,y:from.y + (to.y-from.y)*t)
            guard live(current),let drag = pointer(.leftMouseDragged,current,last)
            else { return "gesture-window-changed" }
            drag.post(tap:.cghidEventTap)
            last = current
            pause(34)
        }
        pause(45)
    }
    // Posting an event does not demonstrate that AppKit accepted it.
    // Downstream checks must confirm AX or screenshot state independently.
    return "gesture-sent-unverified"
}
func perform(_ s:Map) -> String {
    if dog.isTerminated { return "terminated" }
    if s["drag"] != nil || s["flags"] != nil { return fixtureGesture(s) }
    if let token = s["key"] as? String { return key(token) }
    let win = s["window"] as? String
    if let id = (s["id"] ?? s["label"]) as? String {
        let matches = tree(win).filter { item in
            if let width=s["width"] as? Int, Int(item.rect.width.rounded()) != width {return false}
            return s["id"] != nil ? item.id == id : item.labels.contains(id)
        }
        let index = s["index"] as? Int ?? 0
        guard matches.indices.contains(index) else { return "missing" }
        let n = matches[index]
        if !n.enabled { return "disabled" }
        if s["method"] as? String == "hover" {
            let p = CGPoint(x:n.rect.midX,y:n.rect.midY)
            guard hit(p) else { return "not-owned-or-inactive" }
            for dx: CGFloat in [-3, -2, -1, 0] {
                let q = CGPoint(x:p.x+dx, y:p.y)
                guard hit(q) else { return "outside-control" }
                CGWarpMouseCursorPosition(q)
                _ = mouse(q,"move")
                pause(68)
            }
            return "ok"
        }
        if let method = s["method"] as? String, ["click","double","right","move"].contains(method) {
            return mouse(CGPoint(x:n.rect.midX,y:n.rect.midY),method)
        }
        let action = s["action"] as? String ?? "AXPress"
        guard ["AXPress","AXShowMenu","AXIncrement","AXDecrement","AXConfirm","AXCancel"].contains(action) else { return "action-denied" }
        let err = AXUIElementPerformAction(n.element,action as CFString)
        return err == .success ? "ok" : "ax-\(err.rawValue)"
    }
    for method in ["resize","click","move","double","right","scroll"] {
        guard let values = s[method] as? [Int], values.count >= 2 else { continue }
        let frames = tree(win).filter { $0.depth == 0 }
        if method == "resize" {
            guard let w = frames.first, values[0] >= 300,values[1] >= 200 else { return "no-resizable-window" }
            var pt = CGPoint(x:16,y:40), sz = CGSize(width:values[0],height:values[1])
            if let p = AXValueCreate(.cgPoint,&pt) { AXUIElementSetAttributeValue(w.element,"AXPosition" as CFString,p) }
            let err = AXUIElementSetAttributeValue(w.element,"AXSize" as CFString,AXValueCreate(.cgSize,&sz)!)
            return err == .success ? "ok" : "resize-\(err.rawValue)"
        }
        let origin:CGPoint
        if win == nil, let bounds = ownedWindows().first?["box"] as? [Int] {
            origin = CGPoint(x:bounds[0],y:bounds[1])
        } else if let w = frames.first { origin = w.rect.origin }
        else { return "no-window" }
        let p = CGPoint(x:origin.x+CGFloat(values[0]),y:origin.y+CGFloat(values[1]))
        return mouse(p,method,values.count > 2 ? Int32(clamping:values[2]) : 0)
    }
    return "ok"
}
var report = [Map]()
for (index,step) in steps.enumerated() {
    actionNumber=index
    let start = ProcessInfo.processInfo.systemUptime
    var info:Map = ["step":index,"state":perform(step)]
    pause(step["wait"] as? Int ?? 450)
    if let name = step["shot"] as? String { info.merge(try saveShot(name)) { _,new in new } }
    else if deep { info.merge(try saveShot("step-\(index)")) { _,new in new } }
    info["ms"] = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
    print(info)
    report.append(info)
    try write(report,"steps.json")
    if dog.isTerminated { break }
}
if ProcessInfo.processInfo.environment["BATCH"] == "1",
   let tmp = ProcessInfo.processInfo.environment["RUNNER_TEMP"],
   dog.bundleURL?.resolvingSymlinksInPath().path == URL(fileURLWithPath: tmp + "/DogSC.app").resolvingSymlinksInPath().path {
    dog.forceTerminate()
}
