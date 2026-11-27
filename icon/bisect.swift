import AppKit
print("stage: start", flush: true)
let m: CGFloat = 32
let canvas: CGFloat = 1024
let nsImage = NSImage(size: NSSize(width: canvas, height: canvas))
nsImage.lockFocus()
print("stage: focused", flush: true)
guard let ctx = NSGraphicsContext.current?.cgContext else { print("no ctx"); exit(1) }
let bgPath = NSBezierPath(rect: NSRect(x: 0, y: 0, width: canvas, height: canvas))
NSGradient(colors: [.blue, .black])!.draw(in: bgPath, angle: -90)
print("stage: bg gradient", flush: true)
if let vignette = NSGradient(colors: [NSColor.black.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.22)]) {
    ctx.saveGState()
    bgPath.addClip()
    vignette.draw(in: bgPath, relativeCenterPosition: NSPoint(x: 0, y: 0))
    ctx.restoreGState()
}
print("stage: vignette", flush: true)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.shadowBlurRadius = 26
let boxPath = NSBezierPath(roundedRect: NSRect(x: 224, y: 240, width: 576, height: 544), xRadius: 56, yRadius: 56)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.white.setFill()
boxPath.fill()
NSGraphicsContext.restoreGraphicsState()
print("stage: shadowed fill", flush: true)
nsImage.unlockFocus()
print("stage: done", flush: true)
