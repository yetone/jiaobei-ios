import SwiftUI

struct CalibrationSheet: View {
    let viewModel: JiaobeiViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var didJustCalibrate = false

    private var highlightedFace: CupFace? {
        guard !viewModel.usesShakeToss else { return nil }
        if didJustCalibrate && viewModel.streamState.isStreaming {
            return viewModel.currentPredictedFace
        }
        return .flatUp
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GuideHairline()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        FaceExampleView(
                            showsAirPods: !viewModel.usesShakeToss,
                            highlightedFace: highlightedFace
                        )

                        if viewModel.usesShakeToss {
                            GuideCard {
                                Text("手机模式晃一次同时掷出两只筊杯，停手后两杯各自落定，与手机朝向无关，无需校准。")
                                    .font(.footnote)
                                    .foregroundStyle(GuidePalette.inkSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                            }
                        } else {
                            compactStepsStrip
                            liveMetricsCard

                            if viewModel.activeCalibration.isUserCalibrated {
                                Button("恢复默认坐标轴", role: .destructive) {
                                    viewModel.resetCalibrationToDefault()
                                    didJustCalibrate = false
                                }
                                .font(.footnote.weight(.medium))
                                .padding(.top, 2)
                            }

                            if didJustCalibrate {
                                Text("已保存校准，翻到右图姿势确认切换为「凸面朝上」")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(GuidePalette.inkTertiary)
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity)
                }

                if !viewModel.usesShakeToss {
                    GuideHairline()

                    Button("设当前面为「平面朝上」") {
                        if viewModel.calibrateFlatUpFromCurrentPose() {
                            didJustCalibrate = true
                        }
                    }
                    .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
                    .disabled(!viewModel.streamState.isStreaming)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity)
                    .background(GuidePalette.sheetBackground)
                }
            }
            .background(GuidePalette.sheetBackground.ignoresSafeArea())
            .navigationTitle("校准正反面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var compactStepsStrip: some View {
        HStack(spacing: 7) {
            stepTile("01", "耳塞朝上平放")
            stepTile("02", "点下方校准")
            stepTile("03", "翻面确认切换")
        }
    }

    private func stepTile(_ number: String, _ label: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(spacing: 2) {
            Text(number)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(GuidePalette.inkPrimary)
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(GuidePalette.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(GuidePalette.cardSurface)
        .clipShape(shape)
        .overlay(shape.stroke(GuidePalette.hairline, lineWidth: 0.5))
    }

    private var liveMetricsCard: some View {
        GuideCard {
            metricRow(label: "状态", showsDot: true) {
                Text(viewModel.streamState.shortStatus)
                    .font(.system(size: 12.5))
                    .foregroundStyle(GuidePalette.inkSecondary)
            }
            GuideHairline()
            metricRow(label: "当前朝向") {
                Text(viewModel.streamState.isStreaming ? viewModel.currentPredictedFace.title : "—")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GuidePalette.inkPrimary)
            }
            GuideHairline()
            metricRow(label: "法向投影") {
                Text(String(format: "%+.2f", viewModel.liveFlatNormalY))
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(GuidePalette.inkSecondary)
            }
            GuideHairline()
            metricRow(label: "重力向量") {
                Text(
                    String(
                        format: "(%.2f, %.2f, %.2f)",
                        viewModel.liveGravityBody.x,
                        viewModel.liveGravityBody.y,
                        viewModel.liveGravityBody.z
                    )
                )
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(GuidePalette.inkSecondary)
            }
        }
    }

    private func metricRow<Value: View>(
        label: String,
        showsDot: Bool = false,
        @ViewBuilder value: () -> Value
    ) -> some View {
        HStack(spacing: 8) {
            if showsDot {
                GuideStatusDot(color: GuidePalette.sensorDotColor(for: viewModel.streamState))
            }
            Text(label)
                .font(.system(size: 13.5))
                .foregroundStyle(GuidePalette.inkPrimary)
            Spacer()
            value()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
