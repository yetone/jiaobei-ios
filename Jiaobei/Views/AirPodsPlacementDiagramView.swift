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
                     ? "两只耳机出音嘴（耳塞/黑网）全部朝上 · 声音敞开"
                     : "两只耳机翻面，出音嘴全部朝下压紧垫面 · 声音发闷")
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

        // 左右两只 AirPods（对称摆放，清晰展示出音嘴朝向）
        let leftCenterX = size.width * 0.30
        let rightCenterX = size.width * 0.70

        drawAirPod(
            in: &context,
            centerX: leftCenterX,
            padY: padY,
            stemToLeft: true,
            speakerUp: isSpeakerUp,
            label: "L"
        )
        drawAirPod(
            in: &context,
            centerX: rightCenterX,
            padY: padY,
            stemToLeft: false,
            speakerUp: isSpeakerUp,
            label: "R"
        )
    }

    private func drawAirPod(
        in context: inout GraphicsContext,
        centerX: CGFloat,
        padY: CGFloat,
        stemToLeft: Bool,
        speakerUp: Bool,
        label: String
    ) {
        let dir: CGFloat = stemToLeft ? -1 : 1
        let shellFill = colorScheme == .dark ? Color(white: 0.92) : Color.white
        let shellStroke = colorScheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.28)
        let nozzleColor = Color(red: 0.16, green: 0.16, blue: 0.18)
        let tipFill = colorScheme == .dark ? Color(white: 0.78) : Color(white: 0.90)
        let accentWave = speakerUp ? Color.green : Color.orange

        // 耳机主体圆头中心
        let headW: CGFloat = 30
        let headH: CGFloat = 21
        let headCenterY: CGFloat = speakerUp ? (padY - headH * 0.5 - 2) : (padY - headH * 0.5 - 7)
        let headCenterX = centerX - dir * 6

        // 耳机柄（沿垫面水平延伸）
        let stemLen: CGFloat = 32
        let stemThick: CGFloat = 6.5
        let stemY = speakerUp ? (padY - stemThick - 3) : (headCenterY - 2)
        let stemX = stemToLeft ? (headCenterX - stemLen - 4) : (headCenterX + 4)
        let stemRect = CGRect(x: stemX, y: stemY, width: stemLen, height: stemThick)
        let stemPath = Path(roundedRect: stemRect, cornerRadius: stemThick * 0.5)

        // 出音嘴（短颈 + 硅胶耳塞/黑网）
        let nozzleW: CGFloat = 15
        let nozzleH: CGFloat = 8.5
        let nozzleX = headCenterX - nozzleW * 0.5 + dir * 2
        let nozzleY: CGFloat = speakerUp
            ? (headCenterY - headH * 0.5 - nozzleH + 3)
            : (headCenterY + headH * 0.5 - 3)
        let tipRect = CGRect(x: nozzleX - 2, y: nozzleY, width: nozzleW + 4, height: nozzleH)
        let tipPath = Path(roundedRect: tipRect, cornerRadius: 4)

        // 黑网出音孔
        let meshRect = CGRect(
            x: nozzleX + 2,
            y: speakerUp ? nozzleY + 1 : nozzleY + nozzleH - 4,
            width: nozzleW - 4,
            height: 3
        )
        let meshPath = Path(roundedRect: meshRect, cornerRadius: 1.5)

        // 先画投影、再画柄与主体与出音嘴
        let shadowRect = CGRect(x: centerX - 28, y: padY - 2.5, width: 56, height: 4)
        context.fill(Path(ellipseIn: shadowRect), with: .color(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12)))

        context.fill(stemPath, with: .color(shellFill))
        context.stroke(stemPath, with: .color(shellStroke), lineWidth: 1.1)

        // 出音嘴先于主体/或盖在主体边缘
        context.fill(tipPath, with: .color(tipFill))
        context.stroke(tipPath, with: .color(shellStroke), lineWidth: 1.0)
        context.fill(meshPath, with: .color(nozzleColor))

        // 耳机光滑圆润外壳
        let headRect = CGRect(
            x: headCenterX - headW * 0.5,
            y: headCenterY - headH * 0.5,
            width: headW,
            height: headH
        )
        let headPath = Path(roundedRect: headRect, cornerRadius: headH * 0.48)
        context.fill(headPath, with: .color(shellFill))
        context.stroke(headPath, with: .color(shellStroke), lineWidth: 1.2)

        // 壳体微高光表现凸面弧度
        let glossRect = CGRect(
            x: headCenterX - headW * 0.28,
            y: speakerUp ? (headCenterY + 2) : (headCenterY - headH * 0.32),
            width: headW * 0.56,
            height: 4
        )
        context.fill(Path(ellipseIn: glossRect), with: .color(Color.gray.opacity(0.18)))

        // L / R 标识
        context.draw(
            Text(label).font(.system(size: 9, weight: .bold)).foregroundStyle(Color.black.opacity(0.65)),
            at: CGPoint(x: headCenterX, y: headCenterY)
        )

        // 声波方向指示
        let waveOriginX = nozzleX + nozzleW * 0.5
        if speakerUp {
            // 向上敞开的三道声波弧 + 朝上小箭头
            let waveOriginY = nozzleY - 1
            for ring in 1...3 {
                let r = CGFloat(ring) * 6.0 + 2.0
                var arc = Path()
                arc.addArc(
                    center: CGPoint(x: waveOriginX, y: waveOriginY),
                    radius: r,
                    startAngle: .degrees(215),
                    endAngle: .degrees(325),
                    clockwise: false
                )
                context.stroke(
                    arc,
                    with: .color(accentWave.opacity(1.0 - Double(ring) * 0.22)),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
                )
            }
        } else {
            // 朝下贴紧垫面的压迫/衰减示意短弧 + 小提示点
            let contactY = padY + 1
            for ring in 1...2 {
                let r = CGFloat(ring) * 5.0 + 1.5
                var arc = Path()
                arc.addArc(
                    center: CGPoint(x: waveOriginX, y: contactY),
                    radius: r,
                    startAngle: .degrees(30),
                    endAngle: .degrees(150),
                    clockwise: false
                )
                context.stroke(
                    arc,
                    with: .color(accentWave.opacity(0.85 - Double(ring) * 0.25)),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [2.5, 2.5])
                )
            }
            // 上方小箭头指示「光面朝上」
            let arrowX = headCenterX
            let arrowTopY = headCenterY - headH * 0.5 - 12
            var arrow = Path()
            arrow.move(to: CGPoint(x: arrowX, y: arrowTopY))
            arrow.addLine(to: CGPoint(x: arrowX, y: arrowTopY + 8))
            arrow.move(to: CGPoint(x: arrowX - 3.5, y: arrowTopY + 4.5))
            arrow.addLine(to: CGPoint(x: arrowX, y: arrowTopY + 8))
            arrow.addLine(to: CGPoint(x: arrowX + 3.5, y: arrowTopY + 4.5))
            context.stroke(arrow, with: .color(accentWave.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
    }
}
