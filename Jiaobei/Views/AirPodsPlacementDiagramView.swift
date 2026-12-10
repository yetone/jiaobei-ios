import SwiftUI

/// 双耳声学采样时的 AirPods 正反面垫面摆放图
struct AirPodsPlacementDiagramView: View {
    let face: CupFace

    private var isFlatUp: Bool {
        face == .flatUp
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GuidePhotoFrame(
                imageName: isFlatUp ? "guide-dual-flat-up" : "guide-dual-convex-up",
                aspectRatio: 16 / 9,
                maxHeight: 176,
                cornerRadius: 12
            ) {
                VStack {
                    HStack {
                        GuidePhotoBadge(text: isFlatUp ? "① 平面朝上" : "② 凸面朝上")
                        Spacer()
                        GuidePhotoBadge(text: isFlatUp ? "耳塞朝上" : "耳塞朝下")
                    }
                    .padding(9)
                    Spacer()
                }
            }

            HStack(spacing: 6) {
                Image(systemName: isFlatUp ? "speaker.wave.2" : "speaker.slash")
                    .font(.caption2)
                    .foregroundStyle(isFlatUp ? GuidePalette.statusOK : GuidePalette.statusWarn)
                Text(isFlatUp
                     ? "耳塞朝上平放，距手机底部约 30 cm · 声音敞开"
                     : "耳塞斜朝下侧躺，距手机底部约 30 cm · 声音发闷")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isFlatUp
            ? "平面朝上摆放图：左右两只 AirPods 耳塞朝上平放在手机底部前方约 30 厘米处。"
            : "凸面朝上摆放图：左右两只 AirPods 翻面耳塞斜朝下侧躺在手机底部前方约 30 厘米处。")
    }
}
