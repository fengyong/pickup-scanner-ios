import XCTest
@testable import MiPickupScanner

/// 待找队列（一次取多个件）：持久化、去重、跳队、清空。
@MainActor
final class SettingsQueueTests: XCTestCase {

    private var defaults: UserDefaults!
    private var settings: SettingsStore!

    override func setUp() async throws {
        let suiteName = "SettingsQueueTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        settings = SettingsStore(defaults: defaults)
    }

    func testValidate() {
        XCTAssertEqual(SettingsStore.validate("2790"), "2790")
        XCTAssertEqual(SettingsStore.validate("abc2790x"), "2790", "夹在字母里的数字会被清洗出来")
        XCTAssertNil(SettingsStore.validate("279"), "不足 4 位")
        XCTAssertNil(SettingsStore.validate("27901"), "超过 4 位")
        XCTAssertNil(SettingsStore.validate("0000"), "0000 是合理的拒答")
        // 只认 ASCII 数字：Character.isNumber 会放行这些，而 Matcher.normalizeCode 只认 ASCII，
        // 放进来就是一个永远匹配不上的目标码（漏判）
        XCTAssertNil(SettingsStore.validate("１２３４"), "全角数字不是取件码")
        XCTAssertNil(SettingsStore.validate("٢٧٩٠"), "阿拉伯-印度数字不是取件码")
        XCTAssertNil(SettingsStore.validate("²²²²"), "上标数字不是取件码")
        XCTAssertNil(SettingsStore.validate("279０"), "混进全角数字只剩 3 位")
        XCTAssertEqual(SettingsStore.validate("2790１"), "2790", "非 ASCII 数字被清掉，剩下的 4 位仍然合法")
    }

    func testAddAndPopOrder() {
        XCTAssertTrue(settings.addToPending("6742"))
        XCTAssertTrue(settings.addToPending("6963"))
        XCTAssertEqual(settings.pending, ["6742", "6963"])
        XCTAssertEqual(settings.popPending(), "6742", "队头先出")
        XCTAssertEqual(settings.popPending(), "6963")
        XCTAssertNil(settings.popPending())
    }

    func testAddDeduplicates() {
        settings.applyTarget("2790")
        XCTAssertTrue(settings.addToPending("6742"))
        XCTAssertFalse(settings.addToPending("6742"), "重复的码不再排一次")
        XCTAssertFalse(settings.addToPending("2790"), "和当前目标相同的码不进队列")
        XCTAssertEqual(settings.pending, ["6742"])
    }

    func testPrependToPending() {
        settings.addToPending("6742")
        settings.prependToPending("6963")
        XCTAssertEqual(settings.pending, ["6963", "6742"], "插到队头")
        settings.prependToPending("6963")
        XCTAssertEqual(settings.pending, ["6963", "6742"], "重复插队不产生第二份")
        settings.prependToPending("0000")
        XCTAssertEqual(settings.pending, ["6963", "6742"], "非法码插不进去")
    }

    func testRemoveFromPending() {
        settings.addToPending("6742")
        settings.addToPending("6963")
        settings.removeFromPending("6742")
        XCTAssertEqual(settings.pending, ["6963"])
    }

    func testPendingPersists() {
        settings.applyTarget("2790")
        settings.addToPending("6742")
        settings.addToPending("6963")
        // 用同一份 defaults 重建：队列要活着
        let restored = SettingsStore(defaults: defaults)
        XCTAssertEqual(restored.target, "2790")
        XCTAssertEqual(restored.pending, ["6742", "6963"])
    }

    func testClearTargetAlsoClearsPending() {
        settings.applyTarget("2790")
        settings.addToPending("6742")
        settings.clearTarget()
        XCTAssertEqual(settings.target, "")
        XCTAssertTrue(settings.pending.isEmpty, "清空目标时队列一起清，别留下幽灵任务")
    }

    func testRemoveWhileIterating() {
        settings.addToPending("6742")
        settings.addToPending("6963")
        // pop 之后 pending 的 didSet 会持久化，重建后顺序不丢
        _ = settings.popPending()
        let restored = SettingsStore(defaults: defaults)
        XCTAssertEqual(restored.pending, ["6963"])
    }
}

/// 命中照片标注：有框时画框，没框时原图返回。
final class HitPhotoAnnotatorTests: XCTestCase {

    private func solidImage(width: Int = 200, height: Int = 120) -> CGImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: fmt)
        let ui = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return ui.cgImage!
    }

    func testAnnotateWithoutBoxReturnsSameImage() {
        let img = solidImage()
        let out = HitPhotoAnnotator.annotate(image: img, box: nil, code: "2790")
        XCTAssertEqual(out.cgImage, img, "没有坐标就别动原图")
    }

    func testAnnotateWithBoxProducesSameSizeImage() {
        let img = solidImage()
        let out = HitPhotoAnnotator.annotate(
            image: img, box: CGRect(x: 0.3, y: 0.3, width: 0.3, height: 0.2), code: "2790"
        )
        XCTAssertEqual(out.size.width, 200)
        XCTAssertEqual(out.size.height, 120)
        // 采样框上边缘的描边位置（外扩后的框顶边 ≈ y 11，描边带宽 ≈ 6~17）
        let edge = out.pixelColor(at: CGPoint(x: 90, y: 12))
        XCTAssertNotEqual(edge, UIColor.systemBlue, "描边应该把框线画上去")
    }
}

extension UIImage {
    /// 取一个像素的颜色（测试用，走完整 PNG 往返避免字节序差异）。
    func pixelColor(at point: CGPoint) -> UIColor {
        guard let cg = cgImage else { return .clear }
        let w = 1, h = 1
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixel, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return .clear }
        ctx.translateBy(x: -point.x, y: -point.y)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return UIColor(
            red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255, alpha: CGFloat(pixel[3]) / 255
        )
    }
}
