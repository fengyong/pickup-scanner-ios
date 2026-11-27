// Apple Vision 召回率实测：用真实快递堆照片对比本机 OCR 能力
// 用法: swift main.swift <imagePath>
import Foundation
import Vision
import CoreImage
import AppKit

let imagePath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "pile.jpg"

guard let nsImage = NSImage(contentsOfFile: imagePath),
      let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("无法读取图片: \(imagePath)")
    exit(1)
}

print("图片尺寸: \(cgImage.width) x \(cgImage.height)")

// 真值（来自 PROGRESS.md / README.md 实测记录）
let groundTruth = ["4547", "6666", "7252", "2790", "2419", "5673", "6742", "6963", "8053"]

func extractCodes(_ text: String) -> [String] {
    // 简化版抽码：独立 4 位数字
    var out: [String] = []
    var seen = Set<String>()
    for t in text.split(whereSeparator: { !$0.isNumber && !$0.isLetter }) {
        let s = String(t)
        if s.count == 4 && s.allSatisfy({ $0.isNumber }) && !seen.contains(s) {
            seen.insert(s); out.append(s)
        }
    }
    // 数字段恰好 4 位
    var cur = ""
    for ch in text {
        if ch.isNumber { cur.append(ch) } else {
            if cur.count == 4 && !seen.contains(cur) { seen.insert(cur); out.append(cur) }
            cur = ""
        }
    }
    if cur.count == 4 && !seen.contains(cur) { out.append(cur) }
    return out
}

func recognize(_ image: CGImage, level: VNRequestTextRecognitionLevel, label: String,
               correction: Bool = false, roi: CGRect? = nil) {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = level
    req.usesLanguageCorrection = correction
    if #available(macOS 13.0, *) {
        req.revision = VNRecognizeTextRequestRevision3
    }
    if let roi = roi { req.regionOfInterest = roi }
    req.recognitionLanguages = ["zh-Hans", "en-US"]

    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    do {
        try handler.perform([req])
    } catch {
        print("[\(label)] 识别失败: \(error)")
        return
    }

    var allText: [String] = []
    for obs in req.results ?? [] {
        if let cand = obs.topCandidates(1).first {
            allText.append(cand.string)
        }
    }
    let joined = allText.joined(separator: " | ")
    let codes = extractCodes(joined)
    let found = groundTruth.filter { codes.contains($0) }
    let missed = groundTruth.filter { !codes.contains($0) }
    let extra = codes.filter { !groundTruth.contains($0) }
    print("[\(label)] 文本行 \(allText.count) · 抽出码 \(codes.count) 个: \(codes.joined(separator: ","))")
    print("    命中 \(found.count)/\(groundTruth.count): \(found.joined(separator: ","))  漏: [\(missed.joined(separator: ","))]  多余: [\(extra.joined(separator: ","))]")
    print("    原文(前 400 字): \(joined.prefix(400))")
    print("")
}

// 1. 整帧 fast
recognize(cgImage, level: .fast, label: "整帧 fast")

// 2. 整帧 accurate
recognize(cgImage, level: .accurate, label: "整帧 accurate")

// 3. 整帧 accurate + 语言纠错
recognize(cgImage, level: .accurate, label: "整帧 accurate+纠错", correction: true)

// 4. 切块放大：2x2 重叠切块，每块放大 2 倍
func tiledRecognize(image: CGImage, rows: Int, cols: Int, scale: CGFloat, label: String) {
    let w = image.width, h = image.height
    let tileW = w / cols, tileH = h / rows
    var foundSet = Set<String>()
    var extraSet = Set<String>()
    var texts: [String] = []
    for r in 0..<rows {
        for c in 0..<cols {
            // 10% 重叠
            let ovW = tileW / 10, ovH = tileH / 10
            let x = max(0, c * tileW - ovW), y = max(0, r * tileH - ovH)
            let tw = min(tileW + ovW * 2, w - x), th = min(tileH + ovH * 2, h - y)
            guard let crop = image.cropping(to: CGRect(x: x, y: y, width: tw, height: th)) else { continue }
            // 放大
            let scaledW = Int(CGFloat(crop.width) * scale), scaledH = Int(CGFloat(crop.height) * scale)
            guard let ctx = CGContext(data: nil, width: scaledW, height: scaledH, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.interpolationQuality = .high
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: scaledW, height: scaledH))
            guard let scaled = ctx.makeImage() else { continue }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            if #available(macOS 13.0, *) { req.revision = VNRecognizeTextRequestRevision3 }
            req.recognitionLanguages = ["zh-Hans", "en-US"]
            let handler = VNImageRequestHandler(cgImage: scaled, options: [:])
            try? handler.perform([req])
            for obs in req.results ?? [] {
                if let s = obs.topCandidates(1).first { texts.append(s.string) }
            }
        }
    }
    let joined = texts.joined(separator: " | ")
    let codes = extractCodes(joined)
    for code in codes {
        if groundTruth.contains(code) { foundSet.insert(code) } else { extraSet.insert(code) }
    }
    let missed = groundTruth.filter { !foundSet.contains($0) }
    print("[\(label)] 抽出码 \(codes.count) 个: \(codes.joined(separator: ","))")
    print("    命中 \(foundSet.count)/\(groundTruth.count): \(foundSet.sorted().joined(separator: ","))  漏: [\(missed.joined(separator: ","))]  多余: [\(extraSet.sorted().joined(separator: ","))]")
    print("")
}

tiledRecognize(image: cgImage, rows: 2, cols: 2, scale: 2.0, label: "切块 2x2 ×2 放大")
tiledRecognize(image: cgImage, rows: 3, cols: 3, scale: 2.0, label: "切块 3x3 ×2 放大")
tiledRecognize(image: cgImage, rows: 4, cols: 4, scale: 2.5, label: "切块 4x4 ×2.5 放大")
