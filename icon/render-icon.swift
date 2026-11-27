// App 图标渲染脚本：1024×1024，扁平矢量风。
// 主题：快递（白色包裹）+ 数字（标签上的 2790，SF Rounded，与 App 内同款）。
//
// 设计方法（锤子图标的理念）：
//   1. 单一主体，绝对主角是面单上的数字；不放纯装饰元素（四角框已删）。
//   2. 严格几何网格：m=32 为度量单位，所有尺寸/间距取 m 的整数或简单分数。
//   3. 克制的材质：暖白纸箱 + 纸胶带 + 发丝线折缝；投影轻，光影方向统一。
//   4. 用色收敛：蓝底 / 暖白 / 海军蓝三色系，胶带偏暖做一点温度。
//
// 用法: swift render-icon.swift <output.png>
import AppKit
import CoreGraphics

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

// ---------- 网格度量（m = 32） ----------
let m: CGFloat = 32
let canvas: CGFloat = 1024

// 箱体：18m × 17m，水平居中，垂直中心与画布中心重合
let boxW = 18 * m          // 576
let boxH = 17 * m          // 544
let boxRect = NSRect(
    x: (canvas - boxW) / 2,
    y: (canvas - boxH) / 2,
    width: boxW, height: boxH
)
let boxRadius: CGFloat = 1.75 * m   // 56

// 胶带：2.75m 宽，贯穿箱体
let tapeW = 2.75 * m       // 88

// 封箱折线：距箱顶 3.875m
let seamHeight: CGFloat = 3      // 发丝线（≈1pt@1x 的三倍细，图标里保持可见）
let seamY = boxRect.maxY - 3.875 * m

// 面单：11.75m × 5.5m，居中于箱体
let labelW = 11.75 * m     // 376
let labelH = 5.5 * m       // 176
let labelRect = NSRect(
    x: boxRect.midX - labelW / 2,
    y: boxRect.midY - labelH / 2,
    width: labelW, height: labelH
)
let labelRadius: CGFloat = 0.625 * m   // 20

// ---------- 调色 ----------
let bgTop = NSColor(srgbRed: 0.188, green: 0.373, blue: 0.878, alpha: 1)   // #305FE0
let bgBottom = NSColor(srgbRed: 0.075, green: 0.129, blue: 0.400, alpha: 1) // #132166
let boxTop = NSColor(srgbRed: 0.992, green: 0.984, blue: 0.965, alpha: 1)   // #FDFAF6
let boxBottom = NSColor(srgbRed: 0.937, green: 0.914, blue: 0.867, alpha: 1) // #EFE9DD
let tapeFill = NSColor(srgbRed: 0.910, green: 0.855, blue: 0.757, alpha: 1) // #E8DAC2
let tapeEdge = NSColor(srgbRed: 0.812, green: 0.741, blue: 0.612, alpha: 1) // #CFBD9C
let hairline = NSColor(srgbRed: 0.42, green: 0.38, blue: 0.31, alpha: 0.14) // 暖灰发丝线
let digitNavy = NSColor(srgbRed: 0.086, green: 0.129, blue: 0.310, alpha: 1) // #16214F

// ---------- 绘制 ----------
let nsImage = NSImage(size: NSSize(width: canvas, height: canvas))
nsImage.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else {
    print("拿不到绘图上下文"); exit(1)
}

// 背景：垂直渐变 + 轻微暗角
let bgPath = NSBezierPath(rect: NSRect(x: 0, y: 0, width: canvas, height: canvas))
NSGradient(colors: [bgTop, bgBottom])!.draw(in: bgPath, angle: -90)
if let vignette = NSGradient(colors: [
    NSColor.black.withAlphaComponent(0),
    NSColor.black.withAlphaComponent(0.22),
]) {
    // 从中心向四角变暗：画一个大径向渐变覆盖
    ctx.saveGState()
    bgPath.addClip()
    vignette.draw(in: bgPath, relativeCenterPosition: NSPoint(x: 0, y: 0))
    ctx.restoreGState()
}

// 箱体投影（统一光向：正上略偏，影子落在下方）
let boxShadow = NSShadow()
boxShadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
boxShadow.shadowOffset = NSSize(width: 0, height: -14)
boxShadow.shadowBlurRadius = 26

// 箱体：暖白纸感（上浅下深，极缓）
let boxPath = NSBezierPath(roundedRect: boxRect, xRadius: boxRadius, yRadius: boxRadius)
NSGraphicsContext.saveGraphicsState()
boxShadow.set()
NSGradient(colors: [boxTop, boxBottom])!.draw(in: boxPath, angle: -90)
NSGraphicsContext.restoreGraphicsState()

// 胶带：贯穿箱体（裁剪进圆角），两侧各一条发丝边线
ctx.saveGState()
boxPath.addClip()
let tapeRect = NSRect(
    x: boxRect.midX - tapeW / 2, y: boxRect.minY,
    width: tapeW, height: boxRect.height
)
tapeFill.setFill()
NSBezierPath(rect: tapeRect).fill()
tapeEdge.setFill()
NSBezierPath(rect: NSRect(x: tapeRect.minX, y: tapeRect.minY, width: 2, height: tapeRect.height)).fill()
NSBezierPath(rect: NSRect(x: tapeRect.maxX - 2, y: tapeRect.minY, width: 2, height: tapeRect.height)).fill()
ctx.restoreGState()

// 封箱折线：发丝线 + 紧贴其下的 1px 亮线（纸面压痕感）
hairline.setFill()
NSBezierPath(rect: NSRect(
    x: boxRect.minX + 1.75 * m, y: seamY,
    width: boxRect.width - 3.5 * m, height: seamHeight
)).fill()
NSColor.white.withAlphaComponent(0.55).setFill()
NSBezierPath(rect: NSRect(
    x: boxRect.minX + 1.75 * m, y: seamY - 1.5,
    width: boxRect.width - 3.5 * m, height: 1.5
)).fill()

// 面单：白卡 + 轻投影（不再画描边——描边是廉价感的来源）
let labelShadow = NSShadow()
labelShadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
labelShadow.shadowOffset = NSSize(width: 0, height: -5)
labelShadow.shadowBlurRadius = 10
let labelPath = NSBezierPath(roundedRect: labelRect, xRadius: labelRadius, yRadius: labelRadius)
NSGraphicsContext.saveGraphicsState()
labelShadow.set()
NSColor.white.setFill()
labelPath.fill()
NSGraphicsContext.restoreGraphicsState()

// 数字 2790（SF Rounded，与 App 同款）—— 绝对主角，光学居中
// 不放条码等装饰：小尺寸下糊成噪点，且会挤占数字的呼吸空间
let text = "2790" as NSString
let baseFont = NSFont.systemFont(ofSize: 124, weight: .heavy)
let font = baseFont.fontDescriptor.withDesign(.rounded)
    .flatMap { NSFont(descriptor: $0, size: 124) } ?? baseFont
let attrs: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: digitNavy,
    .kern: 10.0,
]
let textSize = text.size(withAttributes: attrs)
// 光学居中：数字无降部，视觉重心略偏上，往下微调 3%
let textPoint = NSPoint(
    x: labelRect.midX - textSize.width / 2,
    y: labelRect.midY - textSize.height / 2 - textSize.height * 0.03
)
text.draw(at: textPoint, withAttributes: attrs)

nsImage.unlockFocus()

// ---------- 输出 PNG（1024、无 alpha —— App 图标不允许透明通道） ----------
// 用 CoreGraphics 重绘缩放 + 编码：NSGraphicsContext(bitmapImageRep:)
// 对 24bpp RGB 位图会返回 nil，AppKit 这条路走不通。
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
