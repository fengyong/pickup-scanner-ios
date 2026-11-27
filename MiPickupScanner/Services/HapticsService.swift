import UIKit

/// 触觉反馈。命中时「短震 + 400ms 后长震」，眼睛不用离开包裹。
enum HapticsService {
    static func hit() {
        let generator = UIImpactFeedbackGenerator(style: .heavy)
        generator.prepare()
        generator.impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let long = UIImpactFeedbackGenerator(style: .rigid)
            long.prepare()
            long.impactOccurred(intensity: 1.0)
        }
    }

    static func tick() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}
