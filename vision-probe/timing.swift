// 计时：各识别路径单帧耗时
import Foundation
import Vision
import AppKit

let imagePath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "pile.jpg"
guard let nsImage = NSImage(contentsOfFile: imagePath),
      let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("无法读取图片"); exit(1)
}

func scaleImage(_ image: CGImage, scale: CGFloat) -> CGImage? {
    let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()
}

func ocr(_ image: CGImage) {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = false
    if #available(macOS 13.0, *) { req.revision = VNRecognizeTextRequestRevision3 }
    req.recognitionLanguages = ["zh-Hans", "en-US"]
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    try? handler.perform([req])
}

func tiles(_ image: CGImage, rows: Int, cols: Int, scale: CGFloat) -> [CGImage] {
    let w = image.width, h = image.height
    let tileW = w / cols, tileH = h / rows
    var out: [CGImage] = []
    for r in 0..<rows {
        for c in 0..<cols {
            let ovW = tileW / 8, ovH = tileH / 8
            let x = max(0, c * tileW - ovW), y = max(0, r * tileH - ovH)
            let tw = min(tileW + ovW * 2, w - x), th = min(tileH + ovH * 2, h - y)
            guard let crop = image.cropping(to: CGRect(x: x, y: y, width: tw, height: th)) else { continue }
            if let scaled = scaleImage(crop, scale: scale) { out.append(scaled) }
        }
    }
    return out
}

func time(_ label: String, _ block: () -> Void) {
    let t0 = Date()
    block()
    let ms = Date().timeIntervalSince(t0) * 1000
    print(String(format: "%@: %.0f ms", label, ms))
}

// 预热
ocr(scaleImage(cgImage, scale: 1.0) ?? cgImage)

time("整帧 accurate") { ocr(cgImage) }
let t33 = tiles(cgImage, rows: 3, cols: 3, scale: 2)
time("3x3 ×2（\(t33.count) 块）") { t33.forEach { ocr($0) } }
let t44 = tiles(cgImage, rows: 4, cols: 4, scale: 2)
time("4x4 ×2（\(t44.count) 块）") { t44.forEach { ocr($0) } }
time("3x3+4x4 合计") { t33.forEach { ocr($0) }; t44.forEach { ocr($0) } }
time("整帧+3x3+4x4 合计") { ocr(cgImage); t33.forEach { ocr($0) }; t44.forEach { ocr($0) } }
