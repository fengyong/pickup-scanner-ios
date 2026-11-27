import XCTest
@testable import MiPickupScanner

/// 识别引擎工厂 + 引擎缓存。
///
/// 守的是「扫描主循环不该每帧新建引擎」这条：以前每帧都
/// RecognitionEngineFactory.make 一次，云端引擎等于每帧重建一份配置对象。
@MainActor
final class EngineFactoryTests: XCTestCase {

    private func makeSettings() -> SettingsStore {
        let suite = "mi-pickup-scanner.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return SettingsStore(defaults: defaults)
    }

    // MARK: - 指纹

    func testSignatureChangesWithEveryCloudField() {
        let settings = makeSettings()

        settings.engineMode = .onDevice
        let onDevice = RecognitionEngineFactory.signature(for: settings)
        XCTAssertEqual(onDevice, "onDevice")

        settings.engineMode = .cloud
        let base = RecognitionEngineFactory.signature(for: settings)
        XCTAssertNotEqual(base, onDevice, "切换引擎模式必须换指纹")

        settings.cloudBaseURL = "https://example.com"
        let withURL = RecognitionEngineFactory.signature(for: settings)
        XCTAssertNotEqual(withURL, base, "改 Base URL 要换指纹")

        settings.cloudAPIKey = "sk-test"
        let withKey = RecognitionEngineFactory.signature(for: settings)
        XCTAssertNotEqual(withKey, withURL, "改 Key 要换指纹")

        settings.cloudModel = "some-other-model"
        let withModel = RecognitionEngineFactory.signature(for: settings)
        XCTAssertNotEqual(withModel, withKey, "改模型要换指纹")

        settings.cloudImageFirst = true
        XCTAssertNotEqual(RecognitionEngineFactory.signature(for: settings), withModel, "改图文顺序要换指纹")
    }

    func testSignatureStableWhenNothingChanged() {
        let settings = makeSettings()
        settings.engineMode = .cloud
        settings.cloudBaseURL = "https://api.minimaxi.com"
        settings.cloudAPIKey = "sk-abc"
        let a = RecognitionEngineFactory.signature(for: settings)
        let b = RecognitionEngineFactory.signature(for: settings)
        XCTAssertEqual(a, b, "设置没动，指纹必须稳定")
    }

    // MARK: - 工厂

    func testMakePicksEngineByMode() {
        let settings = makeSettings()

        settings.engineMode = .onDevice
        XCTAssertTrue(RecognitionEngineFactory.make(settings: settings) is VisionRecognitionEngine)

        settings.engineMode = .cloud
        XCTAssertTrue(RecognitionEngineFactory.make(settings: settings) is CloudRecognitionEngine)
    }

    // MARK: - 缓存

    func testCacheReusesEngineWhenSettingsUnchanged() {
        let settings = makeSettings()
        let cache = RecognitionEngineCache()

        _ = cache.engine(for: settings)
        XCTAssertEqual(cache.buildCount, 1)

        // 模拟扫描主循环连续取 10 帧
        for _ in 0..<10 {
            _ = cache.engine(for: settings)
        }
        XCTAssertEqual(cache.buildCount, 1, "设置没变就不该重建引擎（原来每帧重建一次）")
    }

    func testCacheRebuildsAfterSettingsChange() {
        let settings = makeSettings()
        let cache = RecognitionEngineCache()

        _ = cache.engine(for: settings)
        XCTAssertEqual(cache.buildCount, 1)

        settings.engineMode = .cloud
        _ = cache.engine(for: settings)
        XCTAssertEqual(cache.buildCount, 2, "换引擎模式必须重建引擎")

        settings.cloudModel = "another-model"
        _ = cache.engine(for: settings)
        XCTAssertEqual(cache.buildCount, 3, "设置变了必须重建引擎")
    }
}
