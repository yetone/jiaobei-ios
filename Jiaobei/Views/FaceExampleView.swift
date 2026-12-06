import SwiftUI

/// 「平面」与「凸面」实例图：左右并排，上为筊杯，下为同一面朝上时 AirPods 的真实摆放
struct FaceExampleView: View {
    var showsAirPods: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            column(face: .flatUp, title: "平面朝上", note: showsAirPods ? "耳塞朝上" : "木色平面在上")
            column(face: .convexUp, title: "凸面朝上", note: showsAirPods ? "耳塞朝下 · 自然侧躺" : "朱红拱背在上")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(showsAirPods
            ? "平面朝上：筊杯平面在上，AirPods 耳塞朝上。凸面朝上：筊杯拱背在上，AirPods 耳塞朝下自然侧躺。"
            : "平面朝上：木色平面在上。凸面朝上：朱红拱背在上。")
    }

    private func column(face: CupFace, title: String, note: String) -> some View {
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                CupSilhouetteView(face: face, isActive: true, size: CGSize(width: 76, height: 36))
                surface
                    .frame(height: 6)
            }
            .frame(height: 50, alignment: .bottom)

            if showsAirPods {
                Canvas { context, size in
                    let surfaceY = size.height - 3
                    var line = Path()
                    line.move(to: CGPoint(x: 6, y: surfaceY))
                    line.addLine(to: CGPoint(x: size.width - 6, y: surfaceY))
                    context.stroke(line, with: .color(surfaceColor), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    AirPodsSideDrawing.draw(
                        in: &context,
                        pose: face == .flatUp ? .tipUp : .tipDown,
                        centerX: size.width / 2,
                        surfaceY: surfaceY,
                        mirrored: false,
                        scale: 0.95,
                        colorScheme: colorScheme
                    )
                }
                .frame(height: 50)
            }

            VStack(spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(.tertiarySystemGroupedBackground) : Color(.systemGroupedBackground))
        )
    }

    private var surface: some View {
        Canvas { context, size in
            var line = Path()
            line.move(to: CGPoint(x: 6, y: size.height / 2))
            line.addLine(to: CGPoint(x: size.width - 6, y: size.height / 2))
            context.stroke(line, with: .color(surfaceColor), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
        }
    }

    private var surfaceColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.18)
    }
}
