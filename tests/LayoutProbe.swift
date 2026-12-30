import AppKit
import SwiftUI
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


@MainActor
struct LayoutProbe {
    typealias Record=[String:Any]
    func box(_ r:CGRect)->[CGFloat] {[r.minX,r.minY,r.width,r.height]}
    @available(macOS 15.0,*)
    @MainActor
    func textInventory<V:View>(_ view:V,_ panel:NSPanel,_ dark:Bool,_ original:Data,_ dir:URL,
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

}
