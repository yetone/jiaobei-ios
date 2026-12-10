import SwiftUI
import UIKit

/// 图文引导与校准共用的克制视觉语义（零渐变、纯色表面、发丝线边框、降饱和状态色）
enum GuidePalette {
    static let sheetBackground = dynamic(light: 0xF6F5F2, dark: 0x111110)
    static let cardSurface = dynamic(light: 0xFFFFFF, dark: 0x1B1B1A)
    static let insetSurface = dynamic(light: 0xF1EFEA, dark: 0x242422)

    static let inkPrimary = dynamic(light: 0x161615, dark: 0xF3F2EE)
    static let inkSecondary = dynamic(light: 0x66645F, dark: 0x9B9891)
    static let inkTertiary = dynamic(light: 0x95928B, dark: 0x6C6963)

    static let subtleFill = dynamicAlpha(light: 0x161615, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let trackFill = dynamicAlpha(light: 0x161615, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let hairline = dynamicAlpha(light: 0x161615, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.10)
    static let hairlineStrong = dynamicAlpha(light: 0x161615, lightAlpha: 0.14, dark: 0xFFFFFF, darkAlpha: 0.16)

    static let accentLacquer = dynamic(light: 0x9C2F28, dark: 0xC75A52)
    static let statusOK = dynamic(light: 0x3B7A56, dark: 0x559A72)
    static let statusWarn = dynamic(light: 0xA37532, dark: 0xC29248)
    static let statusError = dynamic(light: 0x9C2F28, dark: 0xC75A52)
    static let iosBlue = dynamic(light: 0x2F6BAE, dark: 0x649AD6)

    static let iosSwitchOff = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 160 / 255, green: 160 / 255, blue: 168 / 255, alpha: 0.30)
            : UIColor(red: 120 / 255, green: 120 / 255, blue: 128 / 255, alpha: 0.28)
    })

    // 浮在浅米白棚拍图角落的胶囊标签：浅/深色模式下底图本身偏浅，固定深墨字保证可读性
    static let badgeBackground = Color(red: 246 / 255, green: 245 / 255, blue: 242 / 255).opacity(0.92)
    static let badgeForeground = Color(red: 22 / 255, green: 22 / 255, blue: 21 / 255)
    static let badgeHairline = Color(red: 22 / 255, green: 22 / 255, blue: 21 / 255).opacity(0.12)

    static func sensorDotColor(for state: SensorStreamState, isPhoneMode: Bool = false) -> Color {
        if isPhoneMode { return statusWarn }
        switch state {
        case .streaming: return statusOK
        case .connectedPaused, .waitingForConnection: return statusWarn
        case .unauthorized, .unavailable: return statusError
        }
    }

    static func sensorStatusText(for state: SensorStreamState, isPhoneMode: Bool = false) -> String {
        if isPhoneMode { return "当前为手机模式" }
        return state.shortStatus
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        dynamicAlpha(light: light, lightAlpha: 1, dark: dark, darkAlpha: 1)
    }

    private static func dynamicAlpha(light: UInt32, lightAlpha: CGFloat, dark: UInt32, darkAlpha: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            let alpha = traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha
            )
        })
    }
}

/// 统一发丝线分隔符
struct GuideHairline: View {
    var body: some View {
        Rectangle()
            .fill(GuidePalette.hairline)
            .frame(height: 0.5)
    }
}

/// 统一纯色发丝线卡片容器
struct GuideCard<Content: View>: View {
    var cornerRadius: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity)
        .background(GuidePalette.cardSurface)
        .clipShape(shape)
        .overlay(shape.stroke(GuidePalette.hairline, lineWidth: 0.5))
    }
}

/// 防撑宽的裁切配图容器（深色模式轻微压低亮度避免刺眼）
struct GuidePhotoFrame<Overlay: View>: View {
    let imageName: String
    let aspectRatio: CGFloat
    var maxHeight: CGFloat? = nil
    var cornerRadius: CGFloat = 14
    @ViewBuilder var overlay: () -> Overlay
    @Environment(\.colorScheme) private var colorScheme

    init(
        imageName: String,
        aspectRatio: CGFloat,
        maxHeight: CGFloat? = nil,
        cornerRadius: CGFloat = 14,
        @ViewBuilder overlay: @escaping () -> Overlay = { EmptyView() }
    ) {
        self.imageName = imageName
        self.aspectRatio = aspectRatio
        self.maxHeight = maxHeight
        self.cornerRadius = cornerRadius
        self.overlay = overlay
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: maxHeight)
            .background(GuidePalette.insetSurface)
            .overlay {
                Image(imageName)
                    .resizable()
                    .scaledToFill()
                    .brightness(colorScheme == .dark ? -0.05 : 0)
            }
            .clipShape(shape)
            .overlay {
                overlay()
            }
            .overlay(shape.stroke(GuidePalette.hairline, lineWidth: 0.5))
    }
}

/// 棚拍图角落的轻量胶囊角标
struct GuidePhotoBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(GuidePalette.badgeForeground)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(GuidePalette.badgeBackground))
            .overlay(Capsule().stroke(GuidePalette.badgeHairline, lineWidth: 0.5))
    }
}

/// 状态圆点
struct GuideStatusDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
    }
}

/// 第 1 步：「运动与健身」系统授权弹窗示意
struct GuidePermissionDialogMock: View {
    let isGranted: Bool

    var body: some View {
        let outerShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let alertShape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        VStack {
            VStack(spacing: 0) {
                Text("“博杯”想访问您的\n运动与健身活动")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(GuidePalette.inkPrimary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                GuideHairline()

                HStack(spacing: 0) {
                    Text("不允许")
                        .font(.system(size: 12.5))
                        .foregroundStyle(GuidePalette.inkTertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)

                    Rectangle()
                        .fill(GuidePalette.hairline)
                        .frame(width: 0.5, height: 34)

                    Group {
                        if isGranted {
                            Label("已允许", systemImage: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(GuidePalette.statusOK)
                        } else {
                            Text("允许")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(GuidePalette.iosBlue)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 2)
                                .overlay(
                                    Capsule()
                                        .stroke(GuidePalette.accentLacquer, lineWidth: 1.5)
                                )
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
            }
            .frame(maxWidth: 252)
            .background(GuidePalette.cardSurface)
            .clipShape(alertShape)
            .overlay(alertShape.stroke(GuidePalette.hairlineStrong, lineWidth: 0.5))
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(GuidePalette.subtleFill)
        .clipShape(outerShape)
        .overlay(outerShape.stroke(GuidePalette.hairline, lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

/// 第 2 步：高还原 iOS 系统「蓝牙 → AirPods ⓘ → 关闭自动人耳检测」双屏示意
struct GuideEarDetectionMocks: View {
    var body: some View {
        VStack(spacing: 7) {
            mockContainer(backTitle: "设置", title: "蓝牙", hint: "点右侧 ⓘ") {
                settingsGroup {
                    HStack {
                        Text("蓝牙")
                            .font(.system(size: 12.5))
                            .foregroundStyle(GuidePalette.inkPrimary)
                        Spacer()
                        miniSwitch(isOn: true)
                            .scaleEffect(0.8, anchor: .trailing)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .opacity(0.38)
                }

                Text("我的设备")
                    .font(.system(size: 10.5))
                    .foregroundStyle(GuidePalette.inkTertiary)
                    .padding(.leading, 10)
                    .padding(.top, 1)

                settingsGroup {
                    HStack {
                        Text("AirPods Pro")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(GuidePalette.inkPrimary)
                        Spacer()
                        HStack(spacing: 8) {
                            Text("已连接")
                                .font(.system(size: 12.5))
                                .foregroundStyle(GuidePalette.inkSecondary)
                            calloutRing(number: "1", hPad: 4, vPad: 4) {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(GuidePalette.iosBlue)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
            }

            Image(systemName: "arrow.down")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(GuidePalette.inkTertiary)

            mockContainer(backTitle: "蓝牙", title: "AirPods Pro", hint: "拨到关闭") {
                settingsGroup {
                    HStack {
                        Text("按住 AirPods")
                        Spacer()
                        Text("噪声控制 ›")
                            .foregroundStyle(GuidePalette.inkSecondary)
                    }
                    .font(.system(size: 12.5))
                    .foregroundStyle(GuidePalette.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .opacity(0.38)

                    GuideHairline()

                    HStack {
                        Text("自动人耳检测")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(GuidePalette.inkPrimary)
                        Spacer()
                        calloutRing(number: "2", hPad: 5, vPad: 4) {
                            miniSwitch(isOn: false)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                    GuideHairline()

                    HStack {
                        Text("麦克风")
                        Spacer()
                        Text("自动 ›")
                            .foregroundStyle(GuidePalette.inkSecondary)
                    }
                    .font(.system(size: 12.5))
                    .foregroundStyle(GuidePalette.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .opacity(0.38)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("操作示意：第一步在系统设置进入蓝牙，点已连接 AirPods 右侧的感叹号图标；第二步把自动人耳检测开关拨到关闭。")
    }

    private func mockContainer<Content: View>(
        backTitle: String,
        title: String,
        hint: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            ZStack {
                HStack {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(backTitle)
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(GuidePalette.iosBlue)
                    Spacer()
                    Text(hint)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(GuidePalette.inkSecondary)
                }

                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GuidePalette.inkPrimary)
            }
            .padding(.horizontal, 2)
            .frame(height: 22)

            content()
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GuidePalette.insetSurface)
        .clipShape(shape)
        .overlay(shape.stroke(GuidePalette.hairlineStrong, lineWidth: 0.5))
    }

    private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return VStack(spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity)
        .background(GuidePalette.cardSurface)
        .clipShape(shape)
        .overlay(shape.stroke(GuidePalette.hairline, lineWidth: 0.5))
    }

    private func miniSwitch(isOn: Bool) -> some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? GuidePalette.statusOK : GuidePalette.iosSwitchOff)
                .frame(width: 44, height: 26)
            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                .frame(width: 22, height: 22)
                .padding(2)
        }
    }

    private func calloutRing<Content: View>(
        number: String,
        hPad: CGFloat,
        vPad: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .overlay(
                Capsule()
                    .stroke(GuidePalette.accentLacquer, lineWidth: 1.8)
            )
            .overlay(alignment: .topLeading) {
                Text(number)
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(GuidePalette.accentLacquer))
                    .overlay(Circle().stroke(GuidePalette.cardSurface, lineWidth: 1.5))
                    .offset(x: -7, y: -7)
            }
    }
}

/// 双耳同抛建议媒体音量刻度条（60% – 85%）
struct GuideVolumeRangeCard: View {
    var body: some View {
        GuideCard(cornerRadius: 12) {
            VStack(spacing: 8) {
                HStack {
                    Text("建议媒体音量")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(GuidePalette.inkPrimary)
                    Spacer()
                    Text("60% – 85%")
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(GuidePalette.inkSecondary)
                }

                GeometryReader { proxy in
                    let w = proxy.size.width
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(GuidePalette.trackFill)
                            .frame(height: 6)

                        UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3)
                            .fill(GuidePalette.inkTertiary.opacity(0.35))
                            .frame(width: w * 0.60, height: 6)

                        Capsule()
                            .fill(GuidePalette.inkPrimary)
                            .frame(width: w * 0.25, height: 6)
                            .offset(x: w * 0.60)
                    }
                }
                .frame(height: 6)

                GeometryReader { proxy in
                    let w = proxy.size.width
                    ZStack(alignment: .leading) {
                        Text("0%")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("60%")
                            .position(x: w * 0.60, y: 6)
                        Text("85%")
                            .position(x: w * 0.85, y: 6)
                        Text("100%")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(GuidePalette.inkTertiary)
                }
                .frame(height: 12)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}

/// 2×2 四种卦象速览卡
struct GuideOutcomeGrid: View {
    private struct Item: Identifiable {
        let id: String
        let title: String
        let meta: String
        let faces: [CupFace]
    }

    private let items: [Item] = [
        Item(id: "sheng", title: "聖筊", meta: "一平一凸 · 可以去做", faces: [.flatUp, .convexUp]),
        Item(id: "xiao", title: "笑筊", meta: "两平朝上 · 再想再掷", faces: [.flatUp, .flatUp]),
        Item(id: "yin", title: "陰筊", meta: "两凸朝上 · 先缓一缓", faces: [.convexUp, .convexUp]),
        Item(id: "li", title: "立筊", meta: "杯身侧立 · 留意细节", faces: [.standing])
    ]

    private let columns = [
        GridItem(.flexible(), spacing: 9),
        GridItem(.flexible(), spacing: 9)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 9) {
            ForEach(items) { item in
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 16.5, weight: .semibold, design: .serif))
                            .foregroundStyle(GuidePalette.inkPrimary)
                        Spacer(minLength: 4)
                        HStack(spacing: 4) {
                            ForEach(Array(item.faces.enumerated()), id: \.offset) { _, face in
                                CupSilhouetteView(face: face, isActive: true, size: CGSize(width: 26, height: 13))
                            }
                        }
                        .accessibilityHidden(true)
                    }

                    Text(item.meta)
                        .font(.system(size: 11.5))
                        .foregroundStyle(GuidePalette.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GuidePalette.cardSurface)
                .clipShape(shape)
                .overlay(shape.stroke(GuidePalette.hairline, lineWidth: 0.5))
                .accessibilityElement(children: .combine)
            }
        }
    }
}
