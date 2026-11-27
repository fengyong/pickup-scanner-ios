import Foundation

/// 多帧投票门槛。和原版 miniprogram/utils/constants.js 保持同一份定义。
enum VoteConfig {
    /// 滑动窗口大小：只看最近 N 帧
    static let window = 5
    /// 精确命中的门槛：窗口里至少这么多帧命中才算数
    static let threshold = 3
    /// 形近命中的门槛：整个窗口里一次精确匹配都没有时用这个（4/5，比精确命中更严）。
    /// 形近本身就更不可靠，门槛理应更高。
    static let shapeThreshold = 4
}
