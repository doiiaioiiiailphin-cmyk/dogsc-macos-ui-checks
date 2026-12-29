
// Isolated test host. All transition properties, highlight paths and the
// export tip plate are original v0.4.3 spans supplied by tour.py.
@main @MainActor private struct TourProbe {
    static func opacity(_ intro: Bool) -> CABasicAnimation {
        let context = CABasicAnimation(keyPath:"opacity")
        if intro {
            /* ENTRANCE */
        } else {
            /* STEP */
        }
        context.fromValue = 0.0
        context.toValue = 1.0
        return context
    }

    static func measure() throws -> [String:[Double]] {
        let width = 4096, height = 32, hz = 480.0
        let host = try FilmTarget(width:width, height:height)
        defer { host.close() }
        let root = CALayer(), marker = CAShapeLayer()
        let stages = [CALayer(), CALayer()]
        let fades = [opacity(true),opacity(false)]
        let glide: CABasicAnimation
        /* GLIDE */
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(x:0,y:0,width:width,height:height)
        marker.frame = root.bounds
        marker.fillColor = NSColor.white.cgColor
        let initial = CGPath(rect:CGRect(x:128,y:0,width:64,height:32),transform:nil)
        let terminal = CGPath(rect:CGRect(x:3712,y:0,width:64,height:32),transform:nil)
        marker.path = terminal
        root.addSublayer(marker)
        glide.fromValue = initial
        glide.toValue = terminal
        for i in 0...1 {
            let layer = stages[i]
            layer.frame = CGRect(x:8+20*i,y:0,width:16,height:height)
            layer.backgroundColor = NSColor.white.cgColor
            root.addSublayer(layer)
        }
        host.renderer.bounds = root.bounds
        host.renderer.layer = root
        let origin = CACurrentMediaTime()+0.5
        glide.beginTime = origin
        marker.add(glide,forKey:"glide")
        for i in 0...1 {
            fades[i].beginTime = origin
            stages[i].add(fades[i],forKey:"fade")
        }
        CATransaction.commit()
        CATransaction.flush()
        _ = try host.sample(origin-0.25)
        var x = [Double](), alpha = [[Double](),[Double]()]
        for i in 0...Int(ceil(glide.duration*hz)) {
            let bytes = try host.sample(origin+Double(i)/hz)
            let row = (height/2)*width
            var mass = 0.0, centroid = 0.0
            for column in 64..<width {
                let value = Double(bytes[(row+column)*4+3])
                mass += value
                centroid += (Double(column)+0.5)*value
            }
            guard mass>62*255 && mass<66*255 else { throw FilmError("Missing native mask for sample \(i)") }
            x.append(centroid/mass)
            for j in 0...1 where i <= Int(ceil(fades[j].duration*hz)) {
                alpha[j].append(Double(bytes[(row+16+20*j)*4+3])/255.0)
            }
        }
        return ["glide":x,"enter":alpha[0],"step":alpha[1]]
    }

    @ViewBuilder static func plate() -> some View {
        /* TIP */
    }

    static func main() throws {
        let app = NSApplication.shared
        let out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let encoder = JSONEncoder()
        try encoder.encode(measure()).write(to:out.appendingPathComponent("times.json"))
        let shapes: [(String,CGFloat,CGFloat,CGFloat)] = [
            ("library",372,645,0), ("canvasbar",1219,42,12), ("inspector",317,645,0),
            ("timeline",1910,267,0), ("cuts",196,32,7), ("settings",106,32,8),
            ("export",76,34,8), ("toggle",28,28,7)
        ]
        var paths = [String:[Command]]()
        for (name,w,h,r) in shapes {
            let path=FirstUseTourHighlight.rounded(r).path(in:CGRect(x:0,y:0,width:w,height:h))
            paths[name]=Command.read(path)
        }
        try encoder.encode(paths).write(to:out.appendingPathComponent("paths.json"))
        for (mode,label,appearance) in [(ColorScheme.light,"light",NSAppearance.Name.aqua),(.dark,"dark",NSAppearance.Name.darkAqua)] {
            app.appearance=NSAppearance(named:appearance)
            for h in [59,76,93,110,127] {
                for k in [1,2] {
                    let rendered = plate().frame(width:263,height:CGFloat(h)).padding(38).environment(\.colorScheme,mode)
                    let renderer = ImageRenderer(content:rendered)
                    renderer.scale = CGFloat(k)
                    guard let cg=renderer.cgImage, let png=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])
                    else { throw FilmError("Failed to render native export hint") }
                    try png.write(to:out.appendingPathComponent("tip.\(label).\(h).\(k)x.png"))
                }
            }
        }
    }
}
