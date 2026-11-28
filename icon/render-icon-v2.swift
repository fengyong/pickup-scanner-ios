// App 图标渲染脚本 v2：1024×1024。
// 主题：微微俯视的真实包裹（正面 + 顶面，一点透视），面单数字 2790 依旧是主角。
//
// 相对 v1 的设计决策：
//   1. v1 的箱体是纯正面平贴，读作「蓝色卡片」而不是「包裹」——v2 加一个向
//      后收敛的顶面，一点透视、左右对称，静止但立刻有了体积。
//   2. 光向统一为「顶光」：顶面最亮、正面次之、地面软投影收在箱底，
//      背景用中心柔光替代 v1 的暗角（暗角发闷）。
//   3. 胶带从顶面翻折到正面，两条胶带边线随透视收敛，真实感来源。
//   4. 用色仍收敛：皇家蓝 / 暖白纸 / 海军蓝数字 + 一条暖胶带。
//
// 用法: swift render-icon-v2.swift <output.png>
import AppKit
import CoreGraphics

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-v2.png"

// ---------- 网格度量（m = 32） ----------
let m: CGFloat = 32
let canvas: CGFloat = 1024

// 正面：17.5m × 13m，水平居中
// 坐标系为 AppKit 左下原点：y 越大越靠画面上方
let frontW = 17.5 * m      // 560
let frontH = 13 * m        // 416
let frontX = (canvas - frontW) / 2   // 232
let frontBottom: CGFloat = 236        // 正面底边（画面下方）
let frontTop = frontBottom + frontH  // 652  正面顶边（折缝棱）
let bottomY: CGFloat = 236
let frontY0 = frontBottom
let frontY1 = frontTop

// 顶面：一点透视，向后（画面上方）收敛到 84% 宽，深度 4.25m
let converge: CGFloat = 0.84
let topDepth = 4.0 * m      // 128
let backW = frontW * converge
let backY = frontY1 + topDepth       // 788 后棱（画面最上）

// 胶带：正面处宽 2.75m，顶面上随透视收敛
let tapeW = 2.75 * m       // 88

// 面单：12.5m × 5.625m，居中于正面
let labelW = 12.5 * m      // 400
let labelH = 5.625 * m     // 180
let frontMidY = (frontY0 + frontY1) / 2
let labelRect = NSRect(
    x: frontX + (frontW - labelW) / 2,
    y: frontMidY - labelH / 2,
    width: labelW, height: labelH
)
let labelRadius: CGFloat = 0.625 * m   // 20
let frontRadius: CGFloat = 14

// ---------- 调色 ----------
let bgTop = NSColor(srgbRed: 0.216, green: 0.427, blue: 0.969, alpha: 1)     // #376DF7
let bgBottom = NSColor(srgbRed: 0.075, green: 0.129, blue: 0.412, alpha: 1)  // #13216A
let boxFrontTop = NSColor(srgbRed: 0.996, green: 0.988, blue: 0.961, alpha: 1) // #FEFCF5
let boxFrontBottom = NSColor(srgbRed: 0.925, green: 0.898, blue: 0.835, alpha: 1) // #ECE5D5
let boxTopFront = NSColor(srgbRed: 1.0, green: 0.996, blue: 0.984, alpha: 1)  // #FFFEFB
let boxTopBack = NSColor(srgbRed: 0.937, green: 0.910, blue: 0.847, alpha: 1) // #EFE8D8
let tapeTop = NSColor(srgbRed: 0.949, green: 0.906, blue: 0.800, alpha: 1)    // #F2E7CC
let tapeFront = NSColor(srgbRed: 0.898, green: 0.839, blue: 0.706, alpha: 1)  // #E5D6B4
let tapeEdge = NSColor(srgbRed: 0.780, green: 0.698, blue: 0.545, alpha: 1)   // #C7B28B
let digitNavy = NSColor(srgbRed: 0.086, green: 0.129, blue: 0.310, alpha: 1)  // #16214F

// ---------- 绘制 ----------
let nsImage = NSImage(size: NSSize(width: canvas, height: canvas))
nsImage.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else {
    print("拿不到绘图上下文"); exit(1)
}

// 背景：垂直渐变 + 主体身后的柔光（替代暗角）
let bgPath = NSBezierPath(rect: NSRect(x: 0, y: 0, width: canvas, height: canvas))
NSGradient(colors: [bgTop, bgBottom])!.draw(in: bgPath, angle: -90)
ctx.saveGState()
bgPath.addClip()
if let glow = NSGradient(colors: [
    NSColor.white.withAlphaComponent(0.20),
    NSColor.white.withAlphaComponent(0),
]) {
    glow.draw(
        in: bgPath,
        relativeCenterPosition: NSPoint(x: 0, y: 0.12)
    )
}
ctx.restoreGState()

// 地面软投影：椭圆径向渐变，箱底下方
let shadowEllipse = NSRect(
    x: frontX + frontW * 0.05, y: frontY0 - 34,
    width: frontW * 0.90, height: 68
)
let shadowPath = NSBezierPath(ovalIn: shadowEllipse)
ctx.saveGState()
shadowPath.addClip()
if let shadowGrad = NSGradient(colors: [
    NSColor.black.withAlphaComponent(0.34),
    NSColor.black.withAlphaComponent(0),
]) {
    shadowGrad.draw(
        in: shadowPath,
        relativeCenterPosition: NSPoint(x: 0, y: 0)
    )
}
ctx.restoreGState()

// ---------- 箱体路径 ----------
func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

// 正面（圆角矩形）
let frontPath = NSBezierPath(
    roundedRect: NSRect(x: frontX, y: frontY0, width: frontW, height: frontH),
    xRadius: frontRadius, yRadius: frontRadius
)

// 顶面（等腰梯形，前棱与正面顶边重合，向后上方收敛）
let inset = frontRadius * 0.72   // 前棱两端往内收一点，让梯形边线斜率与圆角衔接自然
let topPath = NSBezierPath()
topPath.move(to: NSPoint(x: frontX + inset, y: frontY1))
topPath.line(to: NSPoint(x: frontX + frontW - inset, y: frontY1))
topPath.line(to: NSPoint(x: frontX + (frontW + backW) / 2 - inset * converge, y: backY))
topPath.line(to: NSPoint(x: frontX + (frontW - backW) / 2 + inset * converge, y: backY))
topPath.close()

// 顶面：棱线处亮、后棱处略暗（推向远处）
ctx.saveGState()
topPath.addClip()
NSGradient(colors: [boxTopBack, boxTopFront])!.draw(
    in: NSRect(x: frontX, y: frontY1, width: frontW, height: topDepth),
    angle: -90
)
ctx.restoreGState()

// 正面：暖白纸感（上浅下深）
NSGradient(colors: [boxFrontTop, boxFrontBottom])!.draw(in: frontPath, angle: -90)

// 顶面胶带（随透视收敛的四边形）
let tapeHalfFront = tapeW / 2
let tapeHalfBack = tapeHalfFront * converge
let cx = canvas / 2
let tapeTopPath = NSBezierPath()
tapeTopPath.move(to: NSPoint(x: cx - tapeHalfFront, y: frontY1))
tapeTopPath.line(to: NSPoint(x: cx + tapeHalfFront, y: frontY1))
tapeTopPath.line(to: NSPoint(x: cx + tapeHalfBack, y: backY))
tapeTopPath.line(to: NSPoint(x: cx - tapeHalfBack, y: backY))
tapeTopPath.close()
tapeTop.setFill()
tapeTopPath.fill()

// 正面胶带（竖直条，裁进正面圆角）
ctx.saveGState()
frontPath.addClip()
let tapeFrontRect = NSRect(x: cx - tapeHalfFront, y: frontY0, width: tapeW, height: frontH)
tapeFront.setFill()
NSBezierPath(rect: tapeFrontRect).fill()
// 胶带两侧发丝边
tapeEdge.withAlphaComponent(0.85).setFill()
NSBezierPath(rect: NSRect(x: tapeFrontRect.minX, y: tapeFrontRect.minY, width: 2, height: tapeFrontRect.height)).fill()
NSBezierPath(rect: NSRect(x: tapeFrontRect.maxX - 2, y: tapeFrontRect.minY, width: 2, height: tapeFrontRect.height)).fill()
ctx.restoreGState()
// 顶面胶带两侧发丝边
tapeEdge.withAlphaComponent(0.85).setStroke()
let topTapeEdge = NSBezierPath()
topTapeEdge.move(to: NSPoint(x: cx - tapeHalfFront, y: frontY1))
topTapeEdge.line(to: NSPoint(x: cx - tapeHalfBack, y: backY))
topTapeEdge.move(to: NSPoint(x: cx + tapeHalfFront, y: frontY1))
topTapeEdge.line(to: NSPoint(x: cx + tapeHalfBack, y: backY))
topTapeEdge.lineWidth = 2
topTapeEdge.stroke()

// 折缝棱线：顶面与正面交界的高光（纸棱受光，贴在正面顶边）
NSColor.white.withAlphaComponent(0.85).setFill()
NSBezierPath(rect: NSRect(x: frontX + frontRadius * 0.6, y: frontY1 - 2.5, width: frontW - frontRadius * 1.2, height: 2.5)).fill()
// 棱线正下方极浅的接触阴影（顶面压在正面上的体积感）
NSColor.black.withAlphaComponent(0.05).setFill()
NSBezierPath(rect: NSRect(x: frontX + frontRadius * 0.6, y: frontY1 - 12, width: frontW - frontRadius * 1.2, height: 9.5)).fill()

// 箱底内侧的落地暗部（正面最底端一条更深的收边）
ctx.saveGState()
frontPath.addClip()
NSGradient(colors: [
    NSColor.black.withAlphaComponent(0.07),
    NSColor.black.withAlphaComponent(0),
])!.draw(in: NSRect(x: frontX, y: frontY0, width: frontW, height: 40), angle: 90)
ctx.restoreGState()

// ---------- 面单 ----------
let labelShadow = NSShadow()
labelShadow.shadowColor = NSColor.black.withAlphaComponent(0.20)
labelShadow.shadowOffset = NSSize(width: 0, height: -6)
labelShadow.shadowBlurRadius = 14
let labelPath = NSBezierPath(roundedRect: labelRect, xRadius: labelRadius, yRadius: labelRadius)
NSGraphicsContext.saveGraphicsState()
labelShadow.set()
NSGradient(colors: [
    NSColor(srgbRed: 1.0, green: 1.0, blue: 0.996, alpha: 1),
    NSColor(srgbRed: 0.976, green: 0.969, blue: 0.949, alpha: 1),
])!.draw(in: labelPath, angle: -90)
NSGraphicsContext.restoreGraphicsState()

// 数字 2790（SF Rounded Heavy，与 App 内同款）—— 绝对主角，光学居中
let text = "2790" as NSString
let baseFont = NSFont.systemFont(ofSize: 122, weight: .heavy)
let font = baseFont.fontDescriptor.withDesign(.rounded)
    .flatMap { NSFont(descriptor: $0, size: 122) } ?? baseFont
let attrs: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: digitNavy,
    .kern: 8.0,
]
let textSize = text.size(withAttributes: attrs)
let textPoint = NSPoint(
    x: labelRect.midX - textSize.width / 2,
    y: labelRect.midY - textSize.height / 2 - textSize.height * 0.03
)
text.draw(at: textPoint, withAttributes: attrs)

nsImage.unlockFocus()

// ---------- 输出 PNG（1024、无 alpha） ----------
guard let tiff = nsImage.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let src = rep.cgImage else {
    print("位图生成失败"); exit(1)
}
guard let outCtx = CGContext(
    data: nil, width: 1024, height: 1024,
    bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else { print("输出画布创建失败"); exit(1) }
outCtx.interpolationQuality = .high
outCtx.draw(src, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
guard let outCG = outCtx.makeImage() else { print("输出图合成失败"); exit(1) }

let pngData = NSMutableData()
guard let dest = CGImageDestinationCreateWithData(
    pngData, "public.png" as CFString, 1, nil
) else { print("PNG 编码器创建失败"); exit(1) }
CGImageDestinationAddImage(dest, outCG, nil)
guard CGImageDestinationFinalize(dest) else { print("PNG 编码失败"); exit(1) }
do {
    try (pngData as Data).write(to: URL(fileURLWithPath: outPath))
    print("已写入 \(outPath) 1024x1024 RGB")
} catch {
    print("写文件失败: \(error)"); exit(1)
}
