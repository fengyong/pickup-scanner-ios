import XCTest

/// 界面走查：截图各个主要界面供视觉验收。
/// -ui-test-demo 注入命中演示态；-ui-test-clean 清掉残留数据。
final class UITests: XCTestCase {

    private let shotDir = URL(fileURLWithPath: "/tmp/pickup-shots")

    override func setUpWithError() throws {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
    }

    private func snapshot(_ name: String, app: XCUIApplication) {
        let img = app.screenshot().image
        let url = shotDir.appendingPathComponent(name + ".png")
        try? img.pngData()?.write(to: url)
    }

    /// 点掉系统权限弹窗（模拟器里没有相机，允许/不允许都不影响截图）。
    private func dismissPermissionAlerts(app: XCUIApplication) {
        for _ in 0..<3 {
            let alerts = app.alerts
            guard alerts.count > 0 else { return }
            let alert = alerts.element(boundBy: 0)
            if alert.buttons["不允许"].exists {
                alert.buttons["不允许"].tap()
            } else if alert.buttons["允许"].exists {
                alert.buttons["允许"].tap()
            } else {
                return
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
    }

    @discardableResult
    private func waitForTap(_ element: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        element.tap()
        return true
    }

    func testScreens() throws {
        // —— 演示态：命中横幅 ——
        let demo = XCUIApplication()
        demo.launchArguments = ["-ui-test-demo"]
        demo.launch()
        dismissPermissionAlerts(app: demo)
        Thread.sleep(forTimeInterval: 1.0)
        snapshot("01-scan-hit", app: demo)

        // 记录列表（演示态已注入两条）
        waitForTap(demo.tabBars.buttons["记录"])
        _ = demo.navigationBars["记录"].waitForExistence(timeout: 8)
        Thread.sleep(forTimeInterval: 0.5)
        snapshot("02-history", app: demo)

        waitForTap(demo.tabBars.buttons["扫描"])
        Thread.sleep(forTimeInterval: 0.8)

        // 设置页
        waitForTap(demo.buttons["settings-button"])
        Thread.sleep(forTimeInterval: 1.0)
        snapshot("03-settings", app: demo)
        waitForTap(demo.buttons["完成"])
        Thread.sleep(forTimeInterval: 0.6)

        // 手动输入
        waitForTap(demo.buttons["manual-input-button"])
        Thread.sleep(forTimeInterval: 1.0)
        snapshot("04-manual-input", app: demo)
        waitForTap(demo.buttons["取消"])
        demo.terminate()

        // —— 干净态：空扫描 / 空记录 ——
        let clean = XCUIApplication()
        clean.launchArguments = ["-ui-test-clean"]
        clean.launch()
        dismissPermissionAlerts(app: clean)
        Thread.sleep(forTimeInterval: 0.8)
        snapshot("05-scan-idle", app: clean)

        waitForTap(clean.tabBars.buttons["记录"])
        _ = clean.navigationBars["记录"].waitForExistence(timeout: 8)
        Thread.sleep(forTimeInterval: 0.5)
        snapshot("06-history-empty", app: clean)

        clean.terminate()
    }
}
