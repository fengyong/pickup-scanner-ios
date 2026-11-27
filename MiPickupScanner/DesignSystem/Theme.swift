import SwiftUI

/// 设计系统：颜色、字体、玻璃卡片等统一在这里定义。
enum Theme {
    /// 主强调色（电光蓝）
    static let accent = Color(red: 0.04, green: 0.52, blue: 1.0)
    /// 命中绿
    static let success = Color(red: 0.20, green: 0.78, blue: 0.45)
    /// 警示橙（形近匹配）
    static let warning = Color(red: 1.0, green: 0.62, blue: 0.11)
    /// 危险红
    static let danger = Color(red: 1.0, green: 0.27, blue: 0.30)

    /// 取件码专用字体：SF Rounded，等宽数字
    static func codeFont(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .rounded)
    }
}

/// 悬浮在相机上的玻璃卡片。
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
            )
    }
}

/// 圆形玻璃按钮（话筒 / 快门等）。
struct GlassCircleButton: View {
    var systemName: String
    var size: CGFloat = 64
    var tint: Color = .white
    var active: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(
                    Circle().fill(.ultraThinMaterial)
                )
                .overlay(
                    Circle().strokeBorder(
                        active ? Theme.accent : .white.opacity(0.18),
                        lineWidth: active ? 2 : 0.5
                    )
                )
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        }
        .buttonStyle(.plain)
    }
}
