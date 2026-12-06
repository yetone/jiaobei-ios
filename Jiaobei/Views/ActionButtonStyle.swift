import SwiftUI

/// 高对比度自适应按钮样式：
/// - 浅色模式：深墨底 + 白字；深色模式：纯白底 + 深黑字（杜绝深色模式下白底白字）
/// - 统一 48pt 高度，保证并排按钮（如「手动定第二杯」与「重来」）严格等高对齐
struct JiaobeiActionButtonStyle: ButtonStyle {
    enum Emphasis {
        case primary
        case secondary
    }

    let emphasis: Emphasis
    var expandsHorizontally: Bool = true
    var horizontalPadding: CGFloat = 18

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: expandsHorizontally ? .infinity : nil)
            .frame(height: 52)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(backgroundColor)
            )
            .opacity(effectiveOpacity(isPressed: configuration.isPressed))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        switch emphasis {
        case .primary:
            return Color(.systemBackground)
        case .secondary:
            return Color(.label)
        }
    }

    private var backgroundColor: Color {
        switch emphasis {
        case .primary:
            return Color(.label)
        case .secondary:
            return Color(.secondarySystemFill)
        }
    }

    private func effectiveOpacity(isPressed: Bool) -> Double {
        if !isEnabled { return 0.42 }
        return isPressed ? 0.78 : 1.0
    }
}
