// Standalone Core Animation sample. Only the synthetic test label is drawn.
import AppKit
import QuartzCore

final class TestTextContainer: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
func testPhases(at folder: URL, scale: Int) throws {
    let cell = CGSize(width: 48, height: 20)
    let count = 51
    let panel = NSPanel(contentRect: NSRect(x:0, y:0, width:460, height:190),
                        styleMask:[.borderless, .nonactivatingPanel], backing:.buffered, defer:false)
    panel.isReleasedWhenClosed = false
    panel.ignoresMouseEvents = true
    let view = TestTextContainer(frame:panel.contentView!.bounds)
    panel.contentView = view
    view.wantsLayer = true
    defer { panel.close() }
    let group = CALayer()
    let s = CGFloat(scale)
    group.bounds = CGRect(x:0,y:0,width:cell.width*CGFloat(count),height:cell.height*CGFloat(count))
    group.anchorPoint = .zero
    group.position = .zero
    group.masksToBounds = true
    group.contentsScale = s
    group.setAffineTransform(CGAffineTransform(scaleX:s,y:s))
    view.layer!.addSublayer(group)
    let text = NSAttributedString(string:"12:34",attributes:[
        .font:NSFont.monospacedDigitSystemFont(ofSize:10.5,weight:.semibold),
        .foregroundColor:NSColor.white])
    for y in 0..<count {
        for x in 0..<count {
            let item=CATextLayer()
            item.actions=["contents":NSNull()]
            item.contentsScale=s
            item.alignmentMode = .center
            item.truncationMode = .end
            item.frame = CGRect(x:4+CGFloat(x)*(cell.width+0.02/s),
                                y:3+CGFloat(y)*(cell.height+0.02/s),width:40,height:14)
            item.string = text
            group.addSublayer(item)
        }
    }
    CATransaction.flush()
    let w=Int(group.bounds.width)*scale
    let h=Int(group.bounds.height)*scale
    let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                      space:CGColorSpace(name:CGColorSpace.sRGB)!,
                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.clear(CGRect(x:0,y:0,width:w,height:h))
    ctx.translateBy(x:0,y:CGFloat(h))
    ctx.scaleBy(x:s,y:-s)
    group.render(in:ctx)
    let file=folder.appendingPathComponent("phase-\(scale)x.png")
    let image=NSBitmapImageRep(cgImage:ctx.makeImage()!)
    try image.representation(using:.png,properties:[:])!.write(to:file,options:.withoutOverwriting)
}

guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"]=="true", CommandLine.arguments.count==2 else {
    exit(2)
}
let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
_ = NSApplication.shared
try MainActor.assumeIsolated {
    for scale in [1,2] { try testPhases(at:folder,scale:scale) }
}
