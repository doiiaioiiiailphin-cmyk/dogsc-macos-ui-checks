// Reproducible Core Image sampling targets for the DogSC renderer.
// A synthetic high-frequency pattern and half-plane are the only inputs.
import Foundation
import CoreImage
import CoreGraphics

let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let ctx=CIContext()
let space=CGColorSpace(name:CGColorSpace.sRGB)!
func save(_ plane:CIImage,_ key:String,_ rect:CGRect) throws {
    try ctx.writePNGRepresentation(of:plane.cropped(to:rect),to:folder.appendingPathComponent(key+".png"),
                                  format:.RGBA8,colorSpace:space)
}
let w=640,h=480
let bounds=CGRect(x:0,y:0,width:w,height:h)
var bits=Data(count:4*w*h)
for j in 0..<h {
    for i in 0..<w {
        let k=4*(j*w+i)
        bits[k]=UInt8((i*71+(j/5)*3)%256)
        bits[k+1]=UInt8(((j*37+i*53)^(j*9))%256)
        bits[k+2]=UInt8(((i/23+j/37)%2)*215+15)
        bits[k+3]=255
    }
}
let image=CIImage(bitmapData:bits,bytesPerRow:w*4,size:bounds.size,format:.RGBA8,colorSpace:space)
try save(image,"input",bounds)
let source=CIImage(contentsOf:folder.appendingPathComponent("input.png"))!
let target=CGRect(x:0,y:0,width:96,height:72)
var rows=[[String:Any]]()
let gains:[CGFloat]=[0.5,0.98,1,1.25,1.41,1.49,1.5,1.51,1.7,1.9,1.99,2,2.01,2.1,2.4,2.5,2.7,
                        2.8,2.9,3,3.1,3.41,3.98,4,4.01,4.4,5.2,6.05,7.93,8,8.01,9.3,12,16,19.1]
for (index,gain) in gains.enumerated() {
    for mirror in [false,true] {
        let name="target-\(index)-\(mirror ? 1:0)"
        let sx:CGFloat=(mirror ? -1:1)/gain,sy=1/gain
        let tx=target.midX+0.173-sx*319.47,ty=target.midY-0.417-sy*240.26
        let transform=CGAffineTransform(a:sx,b:0,c:0,d:sy,tx:tx,ty:ty)
        let plane=source.clampedToExtent().transformed(by:transform)
        let frame=plane.applyingFilter("CIBlendWithMask",parameters:[
            kCIInputMaskImageKey:CIImage(color:.white).cropped(to:target),
            kCIInputBackgroundImageKey:CIImage(color:.clear).cropped(to:target)])
        try save(frame,name,target)
        rows.append(["name":name,"scale":gain,"matrix":[sx,sy,tx,ty]])
    }
}
for (index,gain) in [CGFloat(2.11),2.15,2.16,2.18,2.2,2.21,2.22,2.2222,2.2223,2.23,2.24,2.249,2.25,
                     2.251,2.26,2.27,2.28,2.3,2.32,2.34,2.35,2.36,2.37,2.38,2.39,4.41,4.44,4.45,4.48,
                     4.499,4.5,4.501,4.55,4.62,4.75,4.8,4.95,5.0,5.15].enumerated() {
    let name="measure-\(index)"
    let sx:CGFloat=1/gain,sy=sx
    let tx=target.midX+0.173-sx*319.47,ty=target.midY-0.417-sy*240.26
    let matrix=CGAffineTransform(a:sx,b:0,c:0,d:sy,tx:tx,ty:ty)
    let placed=source.clampedToExtent().transformed(by:matrix)
    let frame=placed.applyingFilter("CIBlendWithMask",parameters:[
        kCIInputMaskImageKey:CIImage(color:.white).cropped(to:target),
        kCIInputBackgroundImageKey:CIImage(color:.clear).cropped(to:target)])
    try save(frame,name,target)
    rows.append(["name":name,"scale":gain,"matrix":[sx,sy,tx,ty]])
}
let edgeBounds=CGRect(x:0,y:0,width:640,height:64)
let white=CIImage(color:.white).cropped(to:CGRect(x:320,y:-320,width:640,height:704))
let black=CIImage(color:.black).cropped(to:edgeBounds)
let radii=[0.25,0.5,0.75,1,1.5,2,3,4,5,6.22,7,8,9,9.78,10,10.01,12,14,16,22,33,64,90]
for (i,radius) in radii.enumerated() {
    let blurred=white.applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:radius])
    try save(blurred.composited(over:black),"blur-\(i)",edgeBounds)
}
let data=try JSONSerialization.data(withJSONObject:["samples":rows,"radii":radii],options:[.prettyPrinted,.sortedKeys])
try data.write(to:folder.appendingPathComponent("reference.json"))
