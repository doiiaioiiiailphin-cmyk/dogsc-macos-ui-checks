
// Standalone QA only. Film.swift contributes the same offscreen CARenderer
// as the native opening tests. This master measures timing, never application
// screens, fonts or symbols.
@main
@MainActor
private enum PopoverProbe {
    private enum Edge { case top,bottom }
    static func main() throws {
        _ = NSApplication.shared
        let resolvedArrowEdge = Edge.top
        /* DECLARATIONS */
        // The two original animations play independently on calibration
        // layers so that an alpha of zero does not hide the displacement.
        let width=32, height=4096, hz=480.0
        let host = try FilmTarget(width: width, height: height)
        defer { host.close() }
        let root=CALayer(), magnifier=CALayer(), marker=CALayer(), field=CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(x:0,y:0,width:width,height:height)
        magnifier.bounds = CGRect(x:0,y:0,width:16,height:8)
        magnifier.anchorPoint = .zero
        magnifier.position = .zero
        magnifier.transform = CATransform3DMakeScale(1,512,1)
        marker.frame = CGRect(x:4,y:1,width:8,height:1)
        marker.backgroundColor = NSColor.white.cgColor
        marker.allowsEdgeAntialiasing = true
        field.frame = CGRect(x:20,y:0,width:12,height:height)
        field.backgroundColor = NSColor.white.cgColor
        root.addSublayer(magnifier)
        magnifier.addSublayer(marker)
        root.addSublayer(field)
        host.renderer.bounds = root.bounds
        host.renderer.layer = root
        let origin=CACurrentMediaTime()+0.5
        reveal.beginTime=origin
        fade.beginTime=origin
        marker.add(reveal,forKey:"reveal")
        field.add(fade,forKey:"fade")
        CATransaction.commit()
        CATransaction.flush()
        _ = try host.sample(origin-0.25)
        var centroids=[Double](), alphas=[Double]()
        let n=Int(ceil(reveal.duration*hz)), m=Int(ceil(fade.duration*hz))
        for i in 0...max(n,m) {
            let bytes = try host.sample(origin+Double(i)/hz)
            if i <= n {
                var mass=0.0, moment=0.0
                for row in 0..<height {
                    let weight=Double(bytes[(row*width+8)*4+3])
                    mass += weight
                    moment += (Double(row)+0.5)*weight
                }
                guard mass>490*255 && mass<514*255 else { throw FilmError("Invalid marker coverage \(mass) at \(i)") }
                centroids.append(moment/mass)
            }
            if i <= m {
                alphas.append(Double(bytes[(height/2*width+24)*4+3])/255.0)
            }
        }
        let data=try JSONSerialization.data(withJSONObject:[
            "reveal":reveal.duration, "fade":fade.duration,
            "centroids":centroids, "alphas":alphas
        ] as [String:Any],options:[.sortedKeys])
        try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]),options:.withoutOverwriting)
    }
}

