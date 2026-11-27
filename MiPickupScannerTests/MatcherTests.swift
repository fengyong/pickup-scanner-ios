import XCTest
@testable import MiPickupScanner

/// 移植自 tools/test-matcher.js：取件码匹配 + 抽码 + 多帧投票。
final class MatcherTests: XCTestCase {

    // MARK: 取件码匹配

    func testMatchCode() {
        XCTAssertEqual(Matcher.matchCode("2790", "2790").tier, .exact)
        XCTAssertTrue(Matcher.matchCode("2790", "2790").hit)
        XCTAssertEqual(Matcher.matchCode("2790", "279O").tier, .shape)
        XCTAssertTrue(Matcher.matchCode("2790", "279O").hit)
        XCTAssertFalse(Matcher.matchCode("2790", "2791").hit, "差一位绝不命中")
        XCTAssertFalse(Matcher.matchCode("2790", "27900").hit, "长度不同不命中")
    }

    // MARK: 多帧投票

    func testVoteCounterBasic() {
        var v = VoteCounter(window: 5, threshold: 3)
        XCTAssertFalse(v.push(false))
        XCTAssertFalse(v.push(true))
        XCTAssertFalse(v.push(true))
        XCTAssertTrue(v.push(true), "3/5 触发")

        var v2 = VoteCounter(window: 5, threshold: 3)
        XCTAssertFalse(v2.push(true), "孤立的真不触发")
        XCTAssertFalse(v2.push(false))
        XCTAssertFalse(v2.push(true))
        XCTAssertTrue(v2.push(true))
    }

    func testVoteCounterTransition() {
        var v3 = VoteCounter(window: 5, threshold: 3)
        let seq = [false, true, true, true, true, true, true, true]
        let crosses = seq.map { v3.pushWithTransition(toTier($0)).justCrossed }
        XCTAssertEqual(crosses, [false, false, false, true, false, false, false, false],
                       "只在跨过阈值那一帧触发一次")

        var v4 = VoteCounter(window: 5, threshold: 3)
        v4.pushWithTransition(toTier(true))
        v4.pushWithTransition(toTier(true))
        XCTAssertTrue(v4.pushWithTransition(toTier(true)).justCrossed, "连续 3 帧第 3 帧触发")
        XCTAssertFalse(v4.pushWithTransition(toTier(true)).justCrossed, "第 4 帧不再触发")
        XCTAssertTrue(v4.pushWithTransition(toTier(false)).triggered, "移开一帧仍算命中窗口内")

        var v5 = VoteCounter(window: 5, threshold: 3)
        v5.pushWithTransition(toTier(true))
        v5.pushWithTransition(toTier(true))
        v5.pushWithTransition(toTier(true))
        v5.pushWithTransition(toTier(false))
        v5.pushWithTransition(toTier(false))
        v5.pushWithTransition(toTier(false))
        XCTAssertFalse(v5.pushWithTransition(toTier(true)).justCrossed, "移开后再命中 1 帧还不够")
        XCTAssertFalse(v5.pushWithTransition(toTier(true)).justCrossed)
        XCTAssertTrue(v5.pushWithTransition(toTier(true)).justCrossed, "第 3 次重新越过阈值，再次触发")
    }

    // MARK: 抽码

    func testExtractCodes() {
        XCTAssertEqual(Matcher.extractCodes("4547, 6666, 7252, 2790"), ["4547", "6666", "7252", "2790"])
        XCTAssertEqual(Matcher.extractCodes("标签写着 7-9-7252"), ["7252"], "带前缀的标签")
        XCTAssertEqual(Matcher.extractCodes("279O, 4547"), ["279O", "4547"], "形近读法保留字母")
        XCTAssertEqual(Matcher.extractCodes("MUJI"), [], "纯字母不是码")
        XCTAssertEqual(Matcher.extractCodes("NONE"), [])
        XCTAssertEqual(Matcher.extractCodes("13800138000"), [], "11 位数字串不切窗")
        XCTAssertEqual(Matcher.extractCodes("2790, 27901, 12790"), ["2790"], "5 位数字串不切窗")
        XCTAssertEqual(Matcher.extractCodes("取件码827419"), [], "6 位连号不产出码")
        XCTAssertEqual(Matcher.extractCodes("279 0"), ["2790"], "码中间有空格能还原")
        XCTAssertEqual(Matcher.extractCodes("2 7 9 0"), ["2790"], "逐位用空格隔开也能还原")
        XCTAssertEqual(Matcher.extractCodes("2790 7252"), ["2790", "7252"], "两个码不会被合并")
        XCTAssertEqual(Matcher.extractCodes("138 0013 8000"), [], "被空格拆开的手机号整段不出码")
        XCTAssertEqual(Matcher.extractCodes("138****2790"), [], "打码手机号的末四位不是取件码")
        XCTAssertEqual(Matcher.extractCodes("138****8000"), [])
        XCTAssertEqual(Matcher.extractCodes("138-0013-8000"), [])
        XCTAssertEqual(Matcher.extractCodes("138＊＊＊＊2790"), [], "全角打码符号同样识别")
        XCTAssertEqual(Matcher.extractCodes("1380013 8000"), [], "7+4 位的拆分号码不出假码")
        XCTAssertEqual(Matcher.extractCodes("138.0013.8000"), [])
        XCTAssertEqual(Matcher.extractCodes("138/0013/8000"), [])
        XCTAssertEqual(Matcher.extractCodes("138\n0013\n8000"), [])
        XCTAssertEqual(Matcher.extractCodes("2026/11/14"), [], "打印日期里的 2026 不是取件码")
        XCTAssertEqual(Matcher.extractCodes("2790\n7252"), ["2790", "7252"], "换行隔开的两个真码都要留")
        XCTAssertEqual(Matcher.extractCodes("7-9-7252"), ["7252"], "货架号前缀仍然保留真码")
        XCTAssertEqual(Matcher.extractCodes("取件码 2790 手机 138****2790"), ["2790"], "真码不受手机号影响")
        XCTAssertEqual(Matcher.extractCodes(""), [])
    }

    // MARK: 规则 0 不能凭空造出候选码（A23）

    func testRule0DoesNotInventCandidates() {
        XCTAssertEqual(Matcher.extractCodes("279O138****5678"), [], "抹除不会解放出新的形近候选码")
        XCTAssertEqual(Matcher.extractCodes("279O138-0013-8000"), [])
        XCTAssertEqual(Matcher.extractCodes("182A56·*82"), [], "抹除不会造出 182A 这种新候选")
        XCTAssertEqual(Matcher.extractCodes("279O13800138000"), [])
        // 货架前缀：前缀只占 2~4 位时码必须活着
        XCTAssertEqual(Matcher.extractCodes("7-9-7252"), ["7252"])
        XCTAssertEqual(Matcher.extractCodes("12-9-7252"), ["7252"])
        XCTAssertEqual(Matcher.extractCodes("3-12-7252"), ["7252"])
        XCTAssertEqual(Matcher.extractCodes("12-13-7252"), ["7252"])
        // 反例保护
        XCTAssertEqual(Matcher.extractCodes("138 0013 8000"), [])
        XCTAssertEqual(Matcher.extractCodes("138-0013-8000"), [])
        XCTAssertEqual(Matcher.extractCodes("1380013 8000"), [])
        XCTAssertEqual(Matcher.extractCodes("2790 7252"), ["2790", "7252"])
    }

    // MARK: 货架标签不是取件码（A2）

    func testShelfLabelsRejected() {
        XCTAssertEqual(Matcher.extractCodes("B234, C567, D890"), [], "首位字母的货架标签不抽成码")
        XCTAssertEqual(Matcher.extractCodes("B234"), [])
        XCTAssertEqual(Matcher.extractCodes("S123"), [])
        XCTAssertEqual(Matcher.extractCodes("G890"), [])
        XCTAssertEqual(Matcher.extractCodes("D567"), [])
        XCTAssertEqual(Matcher.extractCodes("279O, 4547"), ["279O", "4547"], "末位字母的形近读法仍然保留")
        XCTAssertEqual(Matcher.extractCodes("279o"), ["279o"], "末位小写字母也保留")
        XCTAssertEqual(Matcher.extractCodes("2B34"), [], "中间位置的字母不抽成码")
        XCTAssertEqual(Matcher.extractCodes("B234, 279O, 4547"), ["279O", "4547"])
        XCTAssertFalse(Matcher.matchCode("8234", "B234").hit, "货架标签 B234 不参与形近比较")
        XCTAssertFalse(Matcher.matchCode("8234", "O234").hit, "首位字母不参与形近比较")
        XCTAssertEqual(Matcher.matchCode("8234", "B234").tier, .none)
        XCTAssertTrue(Matcher.matchCode("2790", "279O").hit, "末位字母仍然参与形近比较")
    }

    // MARK: 形近命中要更高的票数（A2）

    func testShapeThreshold() {
        var vs = VoteCounter(window: 5, threshold: 3, shapeThreshold: 4)
        XCTAssertFalse(vs.push(toTier("shape")))
        XCTAssertFalse(vs.push(toTier("shape")))
        XCTAssertFalse(vs.push(toTier("shape")), "形近 3/5 仍不触发")
        XCTAssertTrue(vs.push(toTier("shape")), "形近 4/5 触发")

        var vm = VoteCounter(window: 5, threshold: 3, shapeThreshold: 4)
        XCTAssertFalse(vm.push(toTier("exact")))
        XCTAssertFalse(vm.push(toTier("exact")))
        XCTAssertTrue(vm.push(toTier("exact")), "精确 3/5 触发")
        XCTAssertTrue(vm.push(toTier("shape")), "精确命中之后门槛固定在 3")

        var vx = VoteCounter(window: 5, threshold: 3, shapeThreshold: 4)
        vx.push(toTier("shape")); vx.push(toTier("shape")); vx.push(toTier("shape"))
        let crossed = vx.pushWithTransition(toTier("exact"))
        XCTAssertTrue(crossed.triggered)
        XCTAssertTrue(crossed.justCrossed, "形近 3 帧后来了精确命中 → 正好越过门槛，要提醒")
        XCTAssertEqual(crossed.threshold, 3, "出现精确命中后门槛回到 3")

        var vsr = VoteCounter(window: 5, threshold: 3, shapeThreshold: 4)
        XCTAssertEqual(vsr.effectiveThreshold(), 4, "没有精确命中时门槛是 4")
        vsr.push(toTier("exact"))
        XCTAssertEqual(vsr.effectiveThreshold(), 3, "见过精确命中后门槛固定为 3")
        XCTAssertEqual(vsr.ratio(), 1.0 / 3.0, accuracy: 1e-9, "进度条按当前门槛算")

        XCTAssertEqual(toTier(FrameMatch(hit: true, tier: .shape, code: nil, score: 0)), .shape)
        XCTAssertEqual(toTier(FrameMatch.miss), .none)
        XCTAssertEqual(toTier(true), .exact)
    }

    // MARK: 形近门槛的默认值要有人看守

    func testShapeThresholdDefault() {
        XCTAssertEqual(VoteCounter().shapeThreshold, 4, "不传参时形近门槛默认是 4")
        XCTAssertEqual(VoteCounter(window: 5, threshold: 3).shapeThreshold, 4)
        XCTAssertEqual(VoteCounter().effectiveThreshold(), 4, "默认构造下当前生效门槛是 4")
        var vdef = VoteCounter(window: 5, threshold: 3)
        XCTAssertFalse(vdef.push(toTier("shape")))
        XCTAssertFalse(vdef.push(toTier("shape")))
        XCTAssertFalse(vdef.push(toTier("shape")))
        XCTAssertTrue(vdef.push(toTier("shape")), "默认门槛下形近第 4 帧触发")
    }

    // MARK: 形近折叠对大小写不敏感

    func testFoldCaseInsensitive() {
        XCTAssertEqual(Matcher.matchCode("2790", "279o").tier, .shape, "小写 o 也算形近")
        XCTAssertFalse(Matcher.matchCode("2790", "279l").hit, "小写 l 折成 1 → 2791")
        XCTAssertFalse(Matcher.matchCode("2790", "2798").hit)
        XCTAssertFalse(Matcher.matchCode("2790", "279b").hit, "小写 b 折成 8 → 2798")
        XCTAssertFalse(Matcher.matchCode("2790", "279i").hit, "小写 i 折成 1 → 2791")
        XCTAssertEqual(Matcher.matchCode("2790", "279q").tier, .shape, "小写 q 折成 0 → 2790")
        XCTAssertFalse(Matcher.matchCode("2790", "279s").hit, "小写 s 折成 5 → 2795")
    }

    // MARK: 形近折叠表被完整钉住（A33）

    func testConfusableTablePinned() {
        // 这张表是**误报方向**的闸门：26 个字母 × 10 个末位数字全枚举，
        // 加字母、删字母、改映射三个方向都会打红。
        let expectedFold: [Character: String] = [
            "O": "0", "Q": "0", "D": "0",
            "I": "1", "L": "1", "J": "1", "T": "1",
            "Z": "2", "S": "5", "G": "6", "B": "8",
        ]
        for i in 0..<26 {
            let letter = Character(UnicodeScalar(65 + i)!)
            var want: [String] = []
            var got: [String] = []
            for d in 0...9 {
                if expectedFold[letter] == String(d) { want.append(String(d)) }
                if Matcher.matchCode("279\(d)", "279\(letter)").hit { got.append(String(d)) }
            }
            XCTAssertEqual(got.joined(separator: ","), want.joined(separator: ","),
                           "字母 \(letter) 的折叠映射不匹配")
        }
    }
}
