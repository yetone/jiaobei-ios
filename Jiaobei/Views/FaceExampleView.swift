import SwiftUI

/// 「平面」与「凸面」对照图：上为红木筊杯，下为对应朝向的 AirPods 真实静置姿态
struct FaceExampleView: View {
    var showsAirPods: Bool = true
    var highlightedFace: CupFace? = nil

    var body: some View {
        HStack(spacing: 10) {
            column(
                face: .flatUp,
                cupImage: "guide-cup-flat-up",
                airPodImage: "guide-airpod-flat-up",
                title: "平面朝上",
                note: showsAirPods ? "耳塞朝上平躺" : "木色平面在上"
            )
            column(
                face: .convexUp,
                cupImage: "guide-cup-convex-up",
                airPodImage: "guide-airpod-convex-up",
                title: "凸面朝上",
                note: showsAirPods ? "耳塞朝下侧躺" : "朱红拱背在上"
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(showsAirPods
            ? "平面朝上：筊杯木色平面在上，AirPods 耳塞朝上平躺。凸面朝上：筊杯朱红拱背在上，AirPods 耳塞斜朝下自然侧躺。"
            : "平面朝上：木色平面在上。凸面朝上：朱红拱背在上。")
    }

    private func column(
        face: CupFace,
        cupImage: String,
        airPodImage: String,
        title: String,
        note: String
    ) -> some View {
        let isHighlighted = highlightedFace == face
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(spacing: 6) {
            GuidePhotoFrame(imageName: cupImage, aspectRatio: 3 / 2, cornerRadius: 9)

            if showsAirPods {
                HStack(spacing: 6) {
                    GuideHairline()
                    Text("对应")
                        .font(.system(size: 10))
                        .foregroundStyle(GuidePalette.inkTertiary)
                    GuideHairline()
                }
                .padding(.vertical, 1)

                GuidePhotoFrame(imageName: airPodImage, aspectRatio: 3 / 2, cornerRadius: 9)
            }

            VStack(spacing: 1.5) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GuidePalette.inkPrimary)
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(GuidePalette.inkSecondary)
            }
            .padding(.top, 3)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity)
        .background(GuidePalette.cardSurface)
        .clipShape(shape)
        .overlay(
            shape.stroke(
                isHighlighted ? GuidePalette.accentLacquer : GuidePalette.hairline,
                lineWidth: isHighlighted ? 1.25 : 0.5
            )
        )
        .animation(.easeOut(duration: 0.18), value: isHighlighted)
    }
}
