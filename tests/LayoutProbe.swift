import AppKit
import SwiftUI
// Resolve public SwiftUI text anchors in a second host. Each measured line is
// printed in an isolated row in runner scratch space for font inspection.
// Public test images contain complete UI labels. No PDF or font is exported.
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

    // Compare only complete line rectangles. A changed async preview must not
    // disqualify labels elsewhere. Both pixel buffers remain in memory here.
    private func pixels(_ image:CGImage, in rect:CGRect) -> [UInt8]? {
        guard let crop=image.cropping(to:rect), crop.width>0, crop.height>0,
              let space=CGColorSpace(name:CGColorSpace.sRGB) else {return nil}
        let bytes=crop.width*4
        guard let context=CGContext(data:nil,width:crop.width,height:crop.height,
                     bitsPerComponent:8,bytesPerRow:bytes,space:space,
                     bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
        context.draw(crop,in:CGRect(x:0,y:0,width:crop.width,height:crop.height))
        guard let raw=context.data else {return nil}
        return Array(UnsafeBufferPointer(start:raw.assumingMemoryBound(to:UInt8.self),count:bytes*crop.height))
    }

    private func inspect(_ rect:CGRect,_ original:CGImage,_ observed:CGImage,
                         bounds:CGRect)->Record? {
        guard original.width==observed.width,original.height==observed.height,
              bounds.width>0,bounds.height>0,bounds.contains(rect),!rect.isEmpty else {return nil}
        let scale=CGFloat(original.width)/bounds.width
        let area=rect.insetBy(dx:-1,dy:-1).intersection(bounds)
            .applying(CGAffineTransform(scaleX:scale,y:scale)).integral
        guard let first=pixels(original,in:area),let other=pixels(observed,in:area),
              !first.isEmpty,first.count==other.count else {return nil}
        var changed=0
        var maximum=0
        var visible=0
        for i in stride(from:0,to:first.count,by:4) {
            var delta=0
            var contrast=0
            for k in 0..<4 {
                delta=max(delta,abs(Int(first[i+k])-Int(other[i+k])))
                contrast=max(contrast,abs(Int(first[i+k])-Int(first[k])))
            }
            if contrast>6 {visible+=1}
            if delta>0 {changed+=1}
            maximum=max(maximum,delta)
        }
        return ["box":box(area),"pixels":first.count/4,"changed":changed,"maxDelta":maximum,
                "visiblePixels":visible,"same":changed==0 && visible>0]
    }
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
        var observed:CGImage?
        if let rep=second.bitmapImageRepForCachingDisplay(in:second.bounds) {
            second.cacheDisplay(in:second.bounds,to:rep)
            if let png=rep.representation(using:.png,properties:[:]) {
                same=png==original
                observed=NSBitmapImageRep(data:png)?.cgImage
            }
        }
        let first=original.isEmpty ? nil : NSBitmapImageRep(data:original)?.cgImage
        let rows=receiver.take()
        var lines=[Record]()
        for (i,item) in rows.enumerated() {
            let line=item.row.typographicBounds
            let frame=line.rect.offsetBy(dx:item.origin.x,dy:item.origin.y)
            var fields:Record=["index":i,"viewIndex":item.index,"box":box(frame),
                    "anchor":[item.origin.x,item.origin.y],
                    "baseline":[line.origin.x+item.origin.x,line.origin.y+item.origin.y],
                    "ascent":line.ascent,"descent":line.descent,"leading":line.leading,
                    "truncated":item.truncated,"runs":item.row.count]
            if let first,let observed,
               let region=inspect(frame,first,observed,bounds:second.bounds) {fields["region"]=region}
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
                let env = ProcessInfo.processInfo.environment
                if env["GITHUB_ACTIONS"] == "true", let root = env["DOGSC_UI_OUT"],
                   ["ControlViews", "GroupViews", "SingleViews", "AssistantViews",
                    "AssistantHistoryViews", "LibraryViews", "RecorderViews", "RecorderPickers"].contains(env["CASE"] ?? ""),
                   !name.contains("/"), !name.contains("..") {
                    let folder=URL(fileURLWithPath:root,isDirectory:true)
                        .appendingPathComponent("label-sheets",isDirectory:true)
                    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                    for scale in [1,2] {
                        renderer.scale=CGFloat(scale)
                        guard let image=renderer.cgImage, image.width==1024*scale,
                              image.height==rows.count*48*scale,
                              let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])
                            else { continue }
                        let url=folder.appendingPathComponent(name+"-"+String(scale)+"x.png")
                        try png.write(to:url,options:.withoutOverwriting)
                    }
                }
            }
        }
        return ["observedSamePNG":same,"lines":lines]
    }

}
