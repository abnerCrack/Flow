import AppKit
@main struct RenderIcon {
    static func main() throws {
        let dir = URL(fileURLWithPath:CommandLine.arguments[1])
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
        for size in [16,32,128,256,512] {
            for scale in 1...2 {
                let w = size * scale
                let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:w,
                    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                let cg = NSGraphicsContext(bitmapImageRep:bitmap)!.cgContext
                cg.translateBy(x:0,y:CGFloat(w))
                cg.scaleBy(x:CGFloat(w)/1024,y:-CGFloat(w)/1024)
                render(cg,w)
                let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
                try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name))
            }
        }
    }
    static func render(_ g:CGContext,_ size:Int) {
        func color(_ value:Int, _ alpha:CGFloat=1) -> CGColor {
            CGColor(srgbRed:CGFloat(value>>16)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:alpha)
        }
        func fill(_ p:CGPath,_ col:CGColor,_ dy:CGFloat=0) {
            g.saveGState(); g.translateBy(x:0,y:dy)
            g.addPath(p); g.setFillColor(col); g.fillPath(); g.restoreGState()
        }
        func gradient(_ path:CGPath,_ colors:[CGColor],_ from:CGPoint,_ to:CGPoint) {
            g.saveGState(); g.addPath(path); g.clip()
            g.drawLinearGradient(CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),colors:colors as CFArray,locations:nil)!,
                                 start:from,end:to,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
            g.restoreGState()
        }
        func ellipse(_ x:CGFloat,_ y:CGFloat,_ rx:CGFloat,_ ry:CGFloat,_ col:CGColor) {
            g.setFillColor(col)
            g.fillEllipse(in:.init(x:x-rx,y:y-ry,width:rx*2,height:ry*2))
        }
        func star(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) {
            let p = CGMutablePath()
            p.move(to:.init(x:x,y:y-r))
            for i in 0..<4 {
                let a = CGFloat(i)*CGFloat.pi/2
                p.addQuadCurve(to:CGPoint(x:x+cos(a)*r,y:y+sin(a)*r),
                    control:CGPoint(x:x+(cos(a)+sin(a))*r*0.14,y:y+(sin(a)-cos(a))*r*0.14))
            }
            fill(p,color(0xffffff,0.94))
        }
        let square = CGMutablePath()
        square.move(to:.init(x:512,y:100))
        for i in 0..<4 {
            let t = CGAffineTransform(translationX:512,y:512).rotated(by:CGFloat(i)*CGFloat.pi/2).translatedBy(x:-512,y:-512)
            square.addCurve(to:.init(x:852,y:172),control1:.init(x:708,y:100),control2:.init(x:784,y:100),transform:t)
            square.addCurve(to:.init(x:924,y:512),control1:.init(x:924,y:240),control2:.init(x:924,y:316),transform:t)
        }
        square.closeSubpath()
        g.saveGState()
        g.setShadow(offset:.init(width:0,height:-16),blur:26,color:color(0x021438,0.28))
        fill(square,color(0x113dc7))
        g.restoreGState()
        gradient(square,[color(0x9deeff),color(0x26bafe),color(0x0575ff),color(0x1254ed),color(0x152fd0)],
                 .init(x:310,y:90),.init(x:610,y:939))
        g.saveGState(); g.addPath(square); g.clip()
        let glow = CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),
                              colors:[color(0x8eefff,0.69),color(0x13caff,0)] as CFArray,locations:nil)!
        g.drawRadialGradient(glow,startCenter:.init(x:405,y:378),startRadius:5,endCenter:.init(x:405,y:378),endRadius:525,options:[])
        g.addPath(square); g.setLineWidth(15); g.setStrokeColor(color(0xffffff,0.26)); g.strokePath()
        g.restoreGState()
        let bolt = Bolt.silhouette()
        g.saveGState()
        g.setShadow(offset:.init(width:0,height:-27),blur:43,color:color(0x0028ac,0.55))
        fill(bolt,color(0x6da2f8),23)
        g.restoreGState()
        fill(bolt,color(0xbbdeff),15)
        gradient(bolt,[color(0xffffff),color(0xffffff),color(0xe1f5ff)],.init(x:490,y:222),.init(x:615,y:733))
        g.saveGState(); g.addPath(bolt); g.clip(); g.addPath(bolt)
        g.setLineWidth(18);g.setStrokeColor(color(0xffffff,0.84));g.strokePath();g.restoreGState()
        if size >= 64 {
            star(289,304,53);star(739,696,45);star(774,629,18)
            ellipse(353,223,13,13,color(0xffffff,0.84))
            ellipse(372,524,28,15,color(0x69caff,0.52))
            ellipse(638,524,28,15,color(0x69caff,0.52))
        }
        for x:CGFloat in [427,581] {
            ellipse(x,478, size > 32 ? 23 : 29, size > 32 ? 33 : 38,color(0x083e99))
            if size > 32 { ellipse(x-6,464,8,9,color(0xffffff)) }
        }
        if size > 16 {
            g.setStrokeColor(color(0x083e99));g.setLineCap(.round);g.setLineWidth(size > 32 ? 16 : 24)
            g.move(to:.init(x:477,y:509));g.addCurve(to:.init(x:531,y:509),control1:.init(x:484,y:536),control2:.init(x:524,y:536));g.strokePath()
        }
    }
}
