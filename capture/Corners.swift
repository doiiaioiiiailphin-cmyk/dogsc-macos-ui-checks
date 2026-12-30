// Measure the same SwiftUI RoundedRectangle style used by TextureTile,
// EditorToolbarPressButtonStyle and the rest of the upstream controls.
import SwiftUI
import Foundation

func commands(_ path: CGPath) -> [[Double]] {
    var result = [[Double]]()
    path.applyWithBlock { raw in
        let el = raw.pointee
        let count: Int
        switch el.type {
        case .moveToPoint, .addLineToPoint: count = 1
        case .addQuadCurveToPoint: count = 2
        case .addCurveToPoint: count = 3
        case .closeSubpath: count = 0
        @unknown default: fatalError()
        }
        var row = [Double(el.type.rawValue)]
        for i in 0..<count { row += [Double(el.points[i].x), Double(el.points[i].y)] }
        result.append(row)
    }
    return result
}

var result = [String: [[Double]]]()
for radius in 2...24 {
    let shape = RoundedRectangle(cornerRadius: CGFloat(radius), style: .continuous)
    var sizes = [CGSize(width:160,height:96), CGSize(width:91,height:55),
                 CGSize(width:86,height:52), CGSize(width:113,height:72), CGSize(width:44,height:26)]
    // Short controls may have no straight side between adjacent curves.
    // Request both the full-width and square SwiftUI shape in that range.
    for side in 12...74 where (side <= 40 || side.isMultiple(of: 2)) &&
            side >= radius * 2 - 1 && Double(side) <= 3.2 * Double(radius) {
        sizes.append(CGSize(width:160, height:CGFloat(side)))
        sizes.append(CGSize(width:CGFloat(side), height:CGFloat(side)))
    }
    if radius == 9 {
        sizes += [CGSize(width:26, height:24), CGSize(width:28, height:24)]
    }
    for size in sizes {
        let rect = CGRect(origin:.zero, size:size)
        for half in 0...4 {
            let key = "\(radius)-\(half)-\(Int(size.width))-\(Int(size.height))"
            let path = half == 0 ? shape.path(in:rect) : shape.inset(by:CGFloat(half)/2).path(in:rect)
            result[key] = commands(path.cgPath)
        }
    }
}
let data = try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys])
try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]),options:.atomic)
