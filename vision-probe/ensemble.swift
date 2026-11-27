// 多路合并实验：整帧 + 多种切块，取并集
import Foundation
import Vision
import AppKit

let imagePath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "pile.jpg"
guard let nsImage = NSImage(contentsOfFile: imagePath),
      let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("无法读取图片"); exit(1)
}

let groundTruth = ["4547", "6666", "7252", "2790", "2419", "5673", "6742", "6963", "8053"]

func extractCodes(_ text: String) -> [String] {
    var out: [String] = [], seen = Set<String>()
    func push(_ s: String) { if s.count == 4, s.allSatisfy({ $0.isNumber }), !seen.contains(s) { seen.insert(s); out.append(s) } }
    // 规则1: 独立 4 位 token
    for t in text.split(whereSeparator: { !$0.isNumber && !$0.isLetter }) {
        let s = String(t)
        if s.count == 4, s.allSatisfy({ $0.isNumber }) { push(s) }
    }
    // 规则2: 数字段长度恰好 4
    var cur = ""
    for ch in text { if ch.isNumber { cur.append(ch) } else { push(cur); cur = "" } }
    push(cur)
    return out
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

func contrastImage(_ image: CGImage) -> CGImage? {
    let ci = CIImage(cgImage: image)
    let f = CIFilter(name: "CIColorControls")
    f?.setValue(ci, forKey: kCIInputImageKey)
    f?.setValue(1.4, forKey: kCIInputContrastKey)
    f?.setValue(0.0, forKey: kCIInputSaturationKey)
    guard let out = f?.outputImage else { return nil }
    let ctx = CIContext()
    return ctx.createCGImage(out, from: out.extent)
}

func ocr(_ image: CGImage, correction: Bool = false) -> [String] {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = correction
    if #available(macOS 13.0, *) { req.revision = VNRecognizeTextRequestRevision3 }
    req.recognitionLanguages = ["zh-Hans", "en-US"]
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    try? handler.perform([req])
    var texts: [String] = []
    for obs in req.results ?? [] {
        if let s = obs.topCandidates(1).first { texts.append(s.string) }
    }
    return texts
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

func strips(_ image: CGImage, count: Int, scale: CGFloat) -> [CGImage] {
    let w = image.width, h = image.height
    let stripH = h / count
    var out: [CGImage] = []
    for i in 0..<count {
        let y = max(0, i * stripH - stripH / 10)
        let th = min(stripH + stripH / 5, h - y)
        guard let crop = image.cropping(to: CGRect(x: 0, y: y, width: w, height: th)) else { continue }
        if let scaled = scaleImage(crop, scale: scale) { out.append(scaled) }
    }
    return out
}

// 统计每一路各自的发现，以及并集
struct Pass { let name: String; let texts: [String] }
var passes: [Pass] = []

passes.append(Pass(name: "整帧", texts: ocr(cgImage)))
if let c = contrastImage(cgImage) {
    passes.append(Pass(name: "整帧+对比度", texts: ocr(c)))
}
passes.append(Pass(name: "2x2 ×2", texts: tiles(cgImage, rows: 2, cols: 2, scale: 2).flatMap { ocr($0) }))
passes.append(Pass(name: "3x3 ×2", texts: tiles(cgImage, rows: 3, cols: 3, scale: 2).flatMap { ocr($0) }))
passes.append(Pass(name: "4x4 ×2", texts: tiles(cgImage, rows: 4, cols: 4, scale: 2).flatMap { ocr($0) }))
passes.append(Pass(name: "横条 ×2", texts: strips(cgImage, count: 3, scale: 2).flatMap { ocr($0) }))

var union = Set<String>()
for p in passes {
    let codes = extractCodes(p.texts.joined(separator: " | "))
    let hit = groundTruth.filter { codes.contains($0) }
    let miss = groundTruth.filter { !codes.contains($0) }
    let extra = codes.filter { !groundTruth.contains($0) }
    print("\(p.name): 命中 \(hit.count)/9 [\(hit.joined(separator: ","))] 漏[\(miss.joined(separator: ","))] 多余[\(extra.joined(separator: ","))]")
    union.formUnion(codes)
}

let hitAll = groundTruth.filter { union.contains($0) }
let missAll = groundTruth.filter { !union.contains($0) }
let extraAll = union.filter { !groundTruth.contains($0) }
print("")
print("并集: 命中 \(hitAll.count)/9 [\(hitAll.joined(separator: ","))] 漏[\(missAll.joined(separator: ","))] 多余[\(extraAll.sorted().joined(separator: ","))]")
