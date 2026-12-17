import AppKit

enum Bolt {
    // The icon, sidebar badge and menu bar share this rounded lightning outline.
    static func silhouette() -> CGPath {
        let p = CGMutablePath()
        p.move(to:.init(x:548,y:189))
        func c(_ x1:CGFloat,_ y1:CGFloat,_ x2:CGFloat,_ y2:CGFloat,_ x:CGFloat,_ y:CGFloat){
            p.addCurve(to:.init(x:x,y:y),control1:.init(x:x1,y:y1),control2:.init(x:x2,y:y2))
        }
        c(596,136,676,165,665,241)
        c(660,277,637,352,628,391)
        c(624,407,635,414,651,414)
        c(681,414,713,412,733,417)
        c(787,428,799,487,757,532)
        c(666,627,564,730,466,817)
        c(414,864,342,826,361,753)
        c(369,721,392,653,401,623)
        c(405,608,400,596,381,596)
        c(341,596,311,599,284,591)
        c(233,576,228,519,261,480)
        c(351,380,455,277,548,189)
        p.closeSubpath()
        return p
    }

    static func menuImage() -> NSImage {
        let image = NSImage(size:NSSize(width:19,height:19),flipped:true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.scaleBy(x:0.026,y:0.026)
            cg.translateBy(x:-145,y:-136)
            cg.addPath(silhouette())
            cg.setFillColor(NSColor.black.cgColor)
            cg.fillPath()
            cg.setBlendMode(.clear)
            for x in [435,574] { cg.fillEllipse(in:CGRect(x:x-35,y:445,width:70,height:82)) }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "流向"
        return image
    }
}
