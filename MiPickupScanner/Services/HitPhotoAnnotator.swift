import UIKit

/// 命中照片标注：把命中码的包围盒画框 + 码号小牌。
/// 用户低头看照片找包裹时，一眼看到码在哪张面单上，不用自己在堆里再找一遍。
enum HitPhotoAnnotator {

    /// - Parameter box: 命中码的包围盒，归一化、左上原点；nil 时不画框直接返回原图。
    static func annotate(image: CGImage, box: CGRect?, code: String) -> UIImage {
        let ui = UIImage(cgImage: image)
        guard let box else { return ui }
        let w = CGFloat(image.width), h = CGFloat(image.height)

        // Vision 的框贴着文字。外扩一点，把整张面单标签框进来。
        let padX = box.width * 0.8 + 0.01
        let padY = box.height * 0.55 + 0.01
        let x0 = max(0, box.minX - padX), y0 = max(0, box.minY - padY)
        let x1 = min(1, box.maxX + padX), y1 = min(1, box.maxY + padY)
        let rect = CGRect(x: x0 * w, y: y0 * h, width: (x1 - x0) * w, height: (y1 - y0) * h)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let stroke = max(6, min(w, h) * 0.008)
        let green = UIColor(red: 0.05, green: 0.72, blue: 0.34, alpha: 1)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)

        return renderer.image { ctx in
            let c = ctx.cgContext
            ui.draw(in: CGRect(x: 0, y: 0, width: w, height: h))

            // 双层描边：白底 + 绿框，深浅任何底色上都看得清
            let path = UIBezierPath(roundedRect: rect.insetBy(dx: -stroke, dy: -stroke), cornerRadius: stroke * 2)
            path.lineWidth = stroke * 1.8
            UIColor.white.setStroke()
            path.stroke()
            path.lineWidth = stroke
            green.setStroke()
            path.stroke()

            // 码号小牌：挂在框的左上角；顶部贴边时收到框内侧，右越界时贴右收
            let fontSize = max(30, min(w, h) * 0.05)
            let descriptor = UIFont.systemFont(ofSize: fontSize, weight: .heavy).fontDescriptor
                .withDesign(.rounded)
            let font = descriptor.flatMap { UIFont(descriptor: $0, size: fontSize) }
                ?? UIFont.systemFont(ofSize: fontSize, weight: .heavy)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.white,
            ]
            let textSize = (code as NSString).size(withAttributes: attrs)
            var labelRect = CGRect(
                x: max(stroke, rect.minX - stroke),
                y: rect.minY - stroke * 2.2 - textSize.height,
                width: textSize.width + fontSize * 0.7,
                height: textSize.height + fontSize * 0.4
            )
            if labelRect.minY < stroke {
                labelRect.origin.y = rect.minY + stroke * 1.6
            }
            labelRect.origin.x = min(labelRect.origin.x, w - stroke - labelRect.width)
            let pill = UIBezierPath(
                roundedRect: labelRect,
                cornerRadius: labelRect.height / 2
            )
            green.setFill()
            pill.fill()
            (code as NSString).draw(
                in: labelRect.insetBy(dx: fontSize * 0.35, dy: fontSize * 0.2),
                withAttributes: attrs
            )
            _ = c
        }
    }
}
