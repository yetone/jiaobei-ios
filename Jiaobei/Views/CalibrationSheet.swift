import SwiftUI

struct CalibrationSheet: View {
    let viewModel: JiaobeiViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var didJustCalibrate = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. 将正在输出数据的单只 AirPods 平放在枕头或桌面。")
                        Text("2. 点击下方「设当前面为平面朝上」。")
                        Text("3. 翻转耳机，确认实时判定在「平面朝上」与「凸面朝上」之间切换。")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                } header: {
                    Text("校准步骤")
                }

                Section("实时传感器") {
                    LabeledContent("状态", value: viewModel.streamState.shortStatus)
                    LabeledContent(
                        "当前朝向",
                        value: viewModel.streamState.isStreaming ? viewModel.currentPredictedFace.title : "—"
                    )
                    LabeledContent(
                        "法向投影",
                        value: String(format: "%+.2f", viewModel.liveFlatNormalY)
                    )
                    LabeledContent(
                        "重力向量",
                        value: String(
                            format: "(%.2f, %.2f, %.2f)",
                            viewModel.liveGravityBody.x,
                            viewModel.liveGravityBody.y,
                            viewModel.liveGravityBody.z
                        )
                    )
                }

                Section {
                    Button("设当前躺放面为「平面朝上」") {
                        if viewModel.calibrateFlatUpFromCurrentPose() {
                            didJustCalibrate = true
                        }
                    }
                    .disabled(!viewModel.streamState.isStreaming)

                    if viewModel.activeCalibration.isUserCalibrated {
                        Button("恢复默认坐标轴", role: .destructive) {
                            viewModel.resetCalibrationToDefault()
                            didJustCalibrate = false
                        }
                    }
                } footer: {
                    if didJustCalibrate {
                        Text("已保存校准。可翻转耳机验证正反面切换。")
                    }
                }
            }
            .navigationTitle("校准正反面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
