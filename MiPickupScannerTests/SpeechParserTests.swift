import XCTest
@testable import MiPickupScanner

/// 移植自 tools/test-matcher.js：中文数字 + 指令解析。
final class SpeechParserTests: XCTestCase {

    // MARK: 中文数字 → 阿拉伯数字

    func testChineseToArabic() {
        XCTAssertEqual(SpeechParser.chineseToArabic("二七九零"), "2790", "逐位读法")
        XCTAssertEqual(SpeechParser.chineseToArabic("六七四二"), "6742", "逐位读法")
        XCTAssertEqual(SpeechParser.chineseToArabic("二千七百九十"), "2790", "普通读法")
        XCTAssertEqual(SpeechParser.chineseToArabic("两千七百九十"), "2790", "普通读法")
        XCTAssertEqual(SpeechParser.chineseToArabic("一万二"), "12000", "带万")
        XCTAssertEqual(SpeechParser.chineseToArabic("零"), "0", "单字零")
        XCTAssertEqual(SpeechParser.chineseToArabic("亿"), "", "孤立的「亿」不是数")
        XCTAssertEqual(SpeechParser.chineseToArabic("万"), "", "孤立的「万」不是数")
    }

    // MARK: 从整句里抽码

    func testExtractCode() {
        XCTAssertEqual(SpeechParser.extractCode("我要查询一下。二七九零这个快递。"), "2790", "用户的原话")
        XCTAssertEqual(SpeechParser.extractCode("我要查一下2790这个快递"), "2790", "阿拉伯数字")
        XCTAssertEqual(SpeechParser.extractCode("取件码是二七九零"), "2790", "带前缀")
        XCTAssertEqual(SpeechParser.extractCode("帮我找一下 6742 谢谢"), "6742", "带后缀")
        XCTAssertEqual(SpeechParser.extractCode("我要查询一下"), "", "只有语气词时抽不到码")
    }

    // MARK: 指令解析

    func testParseCommandBasic() {
        let cmd = SpeechParser.parseCommand("我要查询一下。二七九零这个快递。")
        XCTAssertEqual(cmd.action, .query)
        XCTAssertEqual(cmd.code, "2790")
        XCTAssertEqual(SpeechParser.parseCommand("停").action, .stop)
        XCTAssertEqual(SpeechParser.parseCommand("停止扫描").action, .stop)
        XCTAssertEqual(SpeechParser.parseCommand("重新来一个").action, .reset)
        XCTAssertEqual(SpeechParser.parseCommand("二七九零").action, .query)
    }

    // MARK: 无关数字不能改目标码

    func testUnrelatedNumbersDontChangeTarget() {
        XCTAssertEqual(SpeechParser.parseCommand("2790").action, .query, "还没目标码时，裸报 4 位数 = 查询")
        XCTAssertEqual(SpeechParser.parseCommand("2790", hasTarget: true).action, .unknown,
                       "已有目标码时，裸报 4 位数不改目标")
        XCTAssertEqual(SpeechParser.parseCommand("包裹编号 2790", hasTarget: true).action, .unknown,
                       "已有目标码时，无关句里的数字不改目标")
        XCTAssertEqual(SpeechParser.parseCommand("我要查询 2790", hasTarget: true).action, .query,
                       "已有目标码时，带查询词仍然可以改")
        XCTAssertEqual(SpeechParser.parseCommand("我要查询 2790", hasTarget: true).code, "2790")
        XCTAssertEqual(SpeechParser.extractCode("包裹编号 6666 我要查询 2790"), "2790",
                       "抽码优先取查询词之后的那个")
    }

    // MARK: 查询词之后没有码就不许改目标（A3）

    func testQueryWordWithoutCode() {
        XCTAssertEqual(SpeechParser.parseCommand("您有一个包裹待取，编号 6666，请到货架查找", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("您有一个包裹待取，编号 6666，请到货架查找", hasTarget: true).code, "")
        XCTAssertEqual(SpeechParser.parseCommand("请到货架查找", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("我要查询 6742", hasTarget: true).action, .query)
        XCTAssertEqual(SpeechParser.parseCommand("我要查询 6742", hasTarget: true).code, "6742")
        XCTAssertEqual(SpeechParser.parseCommand("帮我找一下 6742", hasTarget: true).code, "6742")
        XCTAssertEqual(SpeechParser.parseCommand("找 6742", hasTarget: true).action, .unknown, "单字「找」不算查询词")
        XCTAssertEqual(SpeechParser.parseCommand("查 6742", hasTarget: true).action, .unknown, "单字「查」不算查询词")
        XCTAssertEqual(SpeechParser.parseCommand("找 6742").action, .query, "没有目标码时，单字「找」不影响裸报数字")
    }

    // MARK: 广播称呼语守卫（A21）

    func testBroadcastAddressGuard() {
        XCTAssertEqual(SpeechParser.parseCommand("请到前台查询，编号 6666 的包裹已到", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("请查询您的包裹编号 6666", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("帮您查询一下，6666 号在 B 区", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("查询取件码 6666 的顾客请到前台", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("大家看看 6666 是不是自己的", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("请到前台查询，编号 6666 的包裹已到", hasTarget: true).code, "")
        // 守卫只拒不放
        XCTAssertEqual(SpeechParser.parseCommand("我要查询 6666", hasTarget: true).code, "6666")
        XCTAssertEqual(SpeechParser.parseCommand("帮我查一下 6666", hasTarget: true).code, "6666")
        XCTAssertEqual(SpeechParser.parseCommand("查询 6666", hasTarget: true).code, "6666")
        XCTAssertEqual(SpeechParser.parseCommand("我要查询一下。二七九零这个快递。", hasTarget: true).code, "2790")
        // 还没有目标码时守卫不生效
        XCTAssertEqual(SpeechParser.parseCommand("编号 6742，请到货架查找").code, "6742")
        XCTAssertEqual(SpeechParser.parseCommand("请查询您的包裹编号 6666").code, "6666")
        // 停止 / 清空不受守卫影响
        XCTAssertEqual(SpeechParser.parseCommand("停止扫描", hasTarget: true).action, .stop)
        XCTAssertEqual(SpeechParser.parseCommand("重新来一个", hasTarget: true).action, .reset)
        // 如实记录残余
        XCTAssertEqual(SpeechParser.parseCommand("查一下 6666 是谁的快递", hasTarget: true).action, .query,
                       "已知残余：只差宾语的句子仍会改目标")
    }

    // MARK: 否定句

    func testNegatedStop() {
        XCTAssertEqual(SpeechParser.parseCommand("不要退出").action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("别结束").action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("不用结束").action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("退出").action, .stop)
        XCTAssertEqual(SpeechParser.parseCommand("结束").action, .stop)
        XCTAssertEqual(SpeechParser.parseCommand("不要结束，我要查询 6742").code, "6742")
        XCTAssertEqual(SpeechParser.parseCommand("不要停，我要查询 6742").action, .query)
        XCTAssertEqual(SpeechParser.parseCommand("不要停，我要查询 6742").code, "6742")
        XCTAssertEqual(SpeechParser.parseCommand("别停了").action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("别找了").action, .stop)
        XCTAssertEqual(SpeechParser.parseCommand("重新来一个").action, .reset)
    }

    // MARK: 整千读法不是取件码

    func testThousandReadingsRejected() {
        XCTAssertEqual(SpeechParser.extractCode("这单运费是一千"), "")
        XCTAssertEqual(SpeechParser.extractCode("快递费两千块"), "")
        XCTAssertEqual(SpeechParser.extractCode("货架八千"), "")
        XCTAssertEqual(SpeechParser.extractCode("二千七百九十"), "2790")
        XCTAssertEqual(SpeechParser.extractCode("两千七百九十"), "2790")
        XCTAssertEqual(SpeechParser.extractCode("两千七"), "", "「两千七」有歧义，宁可拒绝")
    }
}

// MARK: 多件口令 + 加码指令（2026-11-28 扩展）

final class SpeechParserMultiTests: XCTestCase {

    // MARK: 一句话多个码

    func testMultiCodeQuery() {
        let cmd = SpeechParser.parseCommand("我要查询2790和6742")
        XCTAssertEqual(cmd.action, .query)
        XCTAssertEqual(cmd.code, "2790")
        XCTAssertEqual(cmd.codes, ["2790", "6742"], "一句话里的多个码要全部拿到")
    }

    func testMultiCodeChineseReading() {
        let cmd = SpeechParser.parseCommand("我要查询二七九零和六七四二")
        XCTAssertEqual(cmd.action, .query)
        XCTAssertEqual(cmd.codes, ["2790", "6742"], "中文逐位读法也能拿全")
    }

    func testMultiCodeWithTargetStillStrict() {
        // 已有目标码时：只认查询词之后的码，「编号 6666 我要查询 2790 和 6742」
        // 里 6666 是广播内容，不能混进队列
        let cmd = SpeechParser.parseCommand("编号 6666 我要查询 2790 和 6742", hasTarget: true)
        XCTAssertEqual(cmd.action, .query)
        XCTAssertEqual(cmd.codes, ["2790", "6742"])
    }

    func testSingleCodeQueryStillWorks() {
        let cmd = SpeechParser.parseCommand("我要查询 2790", hasTarget: true)
        XCTAssertEqual(cmd.codes, ["2790"], "单个码时 codes 就是它自己")
    }

    func testLooseCodeDoesNotEnterCodes() {
        // 3 位宽松码只用于 code 字段的报错提示，不进多码列表
        let cmd = SpeechParser.parseCommand("我要查询123")
        XCTAssertEqual(cmd.code, "123")
        XCTAssertTrue(cmd.codes.isEmpty)
    }

    // MARK: 加码指令

    func testAddCommand() {
        XCTAssertEqual(SpeechParser.parseCommand("加一个6742", hasTarget: true).action, .add)
        XCTAssertEqual(SpeechParser.parseCommand("加一个6742", hasTarget: true).code, "6742")
        XCTAssertEqual(SpeechParser.parseCommand("再加一个6742", hasTarget: true).action, .add)
        XCTAssertEqual(SpeechParser.parseCommand("还要找6742", hasTarget: true).action, .add)
        XCTAssertEqual(SpeechParser.parseCommand("还要找6742", hasTarget: true).code, "6742")
    }

    func testAddWithoutTargetTreatedSeparately() {
        // 没有目标码时加码词照样返回 .add，由上层决定「直接设目标」
        let cmd = SpeechParser.parseCommand("加一个6742")
        XCTAssertEqual(cmd.action, .add)
        XCTAssertEqual(cmd.code, "6742")
    }

    func testAddWordWithoutCodeGuard() {
        // 已有目标码时，加码词后面必须真的跟着一个码（与查询的 A3 闸门同口径）
        XCTAssertEqual(SpeechParser.parseCommand("再帮我加一个", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("还要找一下", hasTarget: true).code, "")
    }

    func testNegatedAddNotMisread() {
        // 「别再找了」「不要再加了」「不用查了」不是加码指令
        XCTAssertEqual(SpeechParser.parseCommand("别再找了", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("不要再加了", hasTarget: true).action, .unknown)
        XCTAssertEqual(SpeechParser.parseCommand("不用查了，2790 不是我的", hasTarget: true).action, .unknown)
    }

    func testBroadcastGuardBlocksAdd() {
        // 广播称呼语守卫同样要拦住加码词
        XCTAssertEqual(
            SpeechParser.parseCommand("请您加一个6666", hasTarget: true).action,
            .unknown,
            "带称呼语的句子不能改队列"
        )
    }

    func testQueryBeatsAdd() {
        // 查询词和加码词同时出现时，查询优先
        let cmd = SpeechParser.parseCommand("我要查询2790，等下再加一个6742", hasTarget: true)
        XCTAssertEqual(cmd.action, .query)
        XCTAssertEqual(cmd.code, "2790")
    }

    func testAddDoesNotShadowStop() {
        // 停止词优先于加码词（和停止词优先于查询词同一原则）
        XCTAssertEqual(SpeechParser.parseCommand("别找了，退出").action, .stop)
    }

    func testResetBeatsAdd() {
        // 清空词优先于加码词：加码词是本版新增的，原版没有它，
        // 排在后面会把一次清空变成「加码 / 设目标」——方向上是误报
        XCTAssertEqual(SpeechParser.parseCommand("货架不要再来还要查", hasTarget: true).action, .reset)
        XCTAssertEqual(SpeechParser.parseCommand("重新来一个，加一个6742", hasTarget: true).action, .reset)
        // 只有加码词时照旧是加码
        XCTAssertEqual(SpeechParser.parseCommand("加一个6742", hasTarget: true).action, .add)
    }
}
