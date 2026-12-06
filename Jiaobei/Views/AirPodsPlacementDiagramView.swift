import SwiftUI

/// 双耳声学采样时的 AirPods 正反面摆放矢量示意图（原生 SwiftUI Canvas，自动适配浅/深色模式）
struct AirPodsPlacementDiagramView: View {
    let face: CupFace
    @Environment(\.colorScheme) private var colorScheme

    private var isSpeakerUp: Bool {
        face == .flatUp
    }

    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                drawScene(in: &context, size: size)
            }
            .frame(height: 92)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(colorScheme == .dark ? Color(.tertiarySystemGroupedBackground) : Color(.secondarySystemGroupedBackground))
            )

            HStack(spacing: 6) {
                Image(systemName: isSpeakerUp ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.caption2)
                    .foregroundStyle(isSpeakerUp ? Color.green : Color.orange)
                Text(isSpeakerUp
                     ? "耳塞朝上，壳背与柄躺在垫上 · 声音敞开"
                     : "翻面侧躺，耳塞斜朝下贴近垫面 · 声音发闷")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func drawScene(in context: inout GraphicsContext, size: CGSize) {
        let padY = size.height * 0.72
        let padRect = CGRect(x: 12, y: padY, width: size.width - 24, height: size.height - padY - 6)

        // 软垫 / 床面基底
        let padPath = Path(roundedRect: padRect, cornerRadius: 6)
        let padFill = colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.06)
        let padStroke = colorScheme == .dark
            ? Color.white.opacity(0.22)
            : Color.black.opacity(0.18)
        context.fill(padPath, with: .color(padFill))

        var surfaceLine = Path()
        surfaceLine.move(to: CGPoint(x: 14, y: padY))
        surfaceLine.addLine(to: CGPoint(x: size.width - 14, y: padY))
        context.stroke(surfaceLine, with: .color(padStroke), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))

        // 软垫文字标注
        context.draw(
            Text("软垫 / 床面").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary),
            at: CGPoint(x: size.width * 0.5, y: padY + (size.height - padY - 6) * 0.52)
        )

        // 左右两只 AirPods：按真实静置姿态摆放（耳塞朝下时侧躺，耳塞边与柄尾两点着垫，不可能立在耳塞上）
        let pose: AirPodsSideDrawing.Pose = isSpeakerUp ? .tipUp : .tipDown
        for (centerX, mirrored, label) in [(size.width * 0.30, true, "L"), (size.width * 0.70, false, "R")] {
            let info = AirPodsSideDrawing.draw(
                in: &context,
                pose: pose,
                centerX: centerX,
                surfaceY: padY,
                mirrored: mirrored,
                colorScheme: colorScheme,
                label: label
            )
            drawSoundCue(in: &context, info: info, speakerUp: isSpeakerUp)
        }
    }

    /// 声波示意：朝上时声音向上敞开；朝下时出音口离垫面很近，声音被闷住
    private func drawSoundCue(in context: inout GraphicsContext, info: AirPodsSideDrawing.Placement, speakerUp: Bool) {
        let color = speakerUp ? Color.green : Color.orange
        let dir = atan2(info.tipDirection.dy, info.tipDirection.dx)
        let spread = speakerUp ? 55.0 : 42.0
        let center = info.meshCenter
        for ring in 1...(speakerUp ? 3 : 2) {
            let r = CGFloat(ring) * (speakerUp ? 6.0 : 4.5) + 1.5
            var arc = Path()
            arc.addArc(
                center: center,
                radius: r,
                startAngle: .radians(Double(dir)) - .degrees(spread),
                endAngle: .radians(Double(dir)) + .degrees(spread),
                clockwise: false
            )
            context.stroke(
                arc,
                with: .color(color.opacity((speakerUp ? 1.0 : 0.85) - Double(ring) * 0.22)),
                style: speakerUp
                    ? StrokeStyle(lineWidth: 1.6, lineCap: .round)
                    : StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [2.5, 2.5])
            )
        }
    }
}
