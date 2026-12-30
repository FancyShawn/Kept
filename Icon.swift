import AppKit

func color(_ rgb:Int, _ alpha:CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat(rgb >> 16)/255, green:CGFloat((rgb >> 8) & 255)/255, blue:CGFloat(rgb & 255)/255, alpha:alpha)
}
func rounded(_ box:CGRect, _ radius:CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect:box, xRadius:radius, yRadius:radius)
}
func wash(_ path:NSBezierPath,_ top:Int,_ bottom:Int,angle:CGFloat = -90) {
    NSGradient(starting:color(top),ending:color(bottom))!.draw(in:path,angle:angle)
}
func sheet(_ left:CGFloat,_ bottom:CGFloat,_ width:CGFloat,_ rise:CGFloat,_ height:CGFloat,_ corner:CGFloat) -> NSBezierPath {
    let p = rounded(CGRect(x:0,y:0,width:width,height:height),corner)
    p.transform(using:AffineTransform(m11:1,m12:rise/width,m21:0,m22:1,tX:left,tY:bottom))
    return p
}
func render(_ px:Int,_ draw:()->Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using:.png,properties:[:])!
}

// Three leaves and a binding thread form the outline of 册.
func mark(_ pixels:Int, standalone:Bool) {
    let ctx = NSGraphicsContext.current!.cgContext
    let small = pixels <= 32
    if standalone {
        ctx.translateBy(x:512,y:512)
        ctx.scaleBy(x:1.55,y:1.55)
        ctx.translateBy(x:-512,y:-512)
    }
    let pageWidth:CGFloat = small ? 151 : 164
    let step:CGFloat = small ? 196 : 191
    let top = [0xFFFEF4,0xADEDD5,0x5DE6BB]
    let bottom = [0xDBE0D6,0x60C5A9,0x12B396]
    func leaf(_ index:Int) {
        let x = 512 - pageWidth/2 + CGFloat(index-1)*step
        let page = sheet(x,236,pageWidth,76,476,36)
        wash(page,top[index],bottom[index],angle:-60)
    }
    // Cut through the outer leaves, so the space around the thread is
    // transparent in the sidebar and shows the tile colour in the Dock.
    ctx.saveGState()
    let mask = NSBezierPath(rect:CGRect(x:0,y:0,width:1024,height:1024))
    let gap:CGFloat = small ? 142 : 110
    mask.append(NSBezierPath(rect:CGRect(x:140,y:512-gap/2,width:744,height:gap)))
    mask.windingRule = .evenOdd
    mask.addClip()
    leaf(0)
    leaf(2)
    ctx.restoreGState()
    let weight:CGFloat = small ? 64 : 54
    let thread = rounded(CGRect(x:193,y:512-weight/2,width:638,height:weight),weight/2)
    color(0xFFFEF4).setFill()
    thread.fill()
    if !small {
        ctx.saveGState()
        thread.addClip()
        let shade = NSGradient(colors:[color(0x142D29,0),color(0x142D29,0.19),color(0x142D29,0)])!
        shade.draw(from:CGPoint(x:368,y:512),to:CGPoint(x:656,y:512),options:[])
        ctx.restoreGState()
    }
    leaf(1)
}

func icon(_ pixels:Int) {
    let box = rounded(CGRect(x:100,y:100,width:824,height:824),186)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    let scale = CGFloat(pixels)/1024
    ctx.setShadow(offset:CGSize(width:0,height:-12*scale),blur:18*scale,color:color(0x081211,0.22).cgColor)
    color(0x142627).setFill()
    box.fill()
    ctx.restoreGState()
    wash(box,0x293E3C,0x0C181B,angle:-73)
    box.lineWidth = max(4,0.6/scale)
    color(0xFFFFFF,pixels <= 32 ? 0.10 : 0.19).setStroke()
    box.stroke()
    mark(pixels,standalone:false)
}

let base = URL(fileURLWithPath:"build/AppIcon.iconset")
try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for mult in [1,2] {
        let px = size*mult
        let name = "icon_\(size)x\(size)" + (mult == 2 ? "@2x" : "") + ".png"
        try render(px) { icon(px) }.write(to:base.appendingPathComponent(name))
    }
}
try render(160) { mark(160,standalone:true) }.write(to:base.deletingLastPathComponent().appendingPathComponent("KeptMark.png"))
