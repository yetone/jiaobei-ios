import SwiftUI

struct SettingsSheet: View {
    @Bindable var viewModel: JiaobeiViewModel
    var onOpenGuide: (() -> Void)? = nil
    @State private var showAcousticLab = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let onOpenGuide {
                    Section {
                        Button {
                            onOpenGuide()
                        } label: {
                            HStack(spacing: 12) {
                                GuidePhotoFrame(
                                    imageName: "guide-connect-airpods",
                                    aspectRatio: 16 / 10,
                                    maxHeight: 46,
                                    cornerRadius: 8
                                )
                                .frame(width: 72)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("使用与配置图文引导")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color(.label))
                                    Text("连接授权 · 关闭人耳检测 · 校准与轻抛")
                                        .font(.caption)
                                        .foregroundStyle(Color(.secondaryLabel))
                                }

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(.tertiaryLabel))
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                    }
                }

                Section {
                    Picker("实时数据源", selection: $viewModel.sensorSource) {
                        ForEach(SensorSource.allCases) { source in
                            Text(source.title).tag(source)
                        }
                    }
                } header: {
                    Text("传感器")
                } footer: {
                    Text("默认读取 AirPods 姿态传感器；手边没有耳机时可切到 iPhone 本机陀螺仪。")
                }

                Section {
                    Picker("抛掷灵敏度", selection: $viewModel.sensitivityMode) {
                        ForEach(JiaobeiViewModel.SensitivityPreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                } footer: {
                    Text(viewModel.sensitivityMode.detail)
                }

                Section {
                    Button {
                        showAcousticLab = true
                    } label: {
                        HStack {
                            Label("双耳声学感知实验室", systemImage: "waveform.and.mic")
                            Spacer()
                            Text(acousticLabBadge)
                                .font(.caption)
                                .foregroundStyle(viewModel.canUseDualAcousticThrow ? GuidePalette.statusOK : Color.secondary)
                        }
                    }
                } header: {
                    Text("双耳同抛（声学感知）")
                } footer: {
                    Text("完成一次垫面摆放采样即可开启一抛定卦。音频仅在本机实时计算，不录音也不上传。")
                }

                Section("声音与触感") {
                    Toggle("古韵背景音乐", isOn: $viewModel.bgmEnabled)
                    Toggle("木质音效与卦象配乐", isOn: $viewModel.soundEnabled)
                    Toggle("触觉反馈", isOn: $viewModel.hapticsEnabled)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showAcousticLab) {
                AcousticLabSheet(viewModel: viewModel)
            }
        }
    }

    private var acousticLabBadge: String {
        if viewModel.canUseDualAcousticThrow {
            return "已开启"
        }
        if viewModel.acousticCalibration?.isComplete == true {
            return "已校准"
        }
        return "待实测"
    }
}
