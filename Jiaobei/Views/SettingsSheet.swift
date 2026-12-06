import SwiftUI

struct SettingsSheet: View {
    @Bindable var viewModel: JiaobeiViewModel
    var onOpenGuide: (() -> Void)? = nil
    @State private var showAcousticLab = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("实时数据源", selection: $viewModel.sensorSource) {
                        ForEach(SensorSource.allCases) { source in
                            Text(source.title).tag(source)
                        }
                    }

                    if let onOpenGuide {
                        Button {
                            onOpenGuide()
                        } label: {
                            Label("AirPods 连接与配置教程", systemImage: "questionmark.circle")
                        }
                    }
                } header: {
                    Text("传感器")
                } footer: {
                    Text("默认读取 AirPods 真实姿态传感器；暂无 AirPods 时可切换为 iPhone 本机陀螺仪。")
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
                                .foregroundStyle(viewModel.canUseDualAcousticThrow ? Color.green : Color.secondary)
                        }
                    }
                } header: {
                    Text("双耳同抛（声学感知）")
                } footer: {
                    Text("主耳读取 Core Motion 陀螺仪，副耳通过 AirPods 立体声 A2DP 轻柔探测音与机身麦克风频谱衰减辨识正反朝向，实现一抛双杯同时起卦。音频仅在本地实时计算，绝不录音或上传。")
                }

                Section("声音与触感") {
                    Toggle("古韵背景音乐", isOn: $viewModel.bgmEnabled)
                    Toggle("木质音效与卦象配乐", isOn: $viewModel.soundEnabled)
                    Toggle("触觉反馈", isOn: $viewModel.hapticsEnabled)
                }

                Section("AirPods 离耳实抛要点") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. 打开系统「设置 → 蓝牙 → AirPods ⓘ」，关闭「自动人耳检测」，避免离耳后暂停输出数据。")
                        Text("2. 默认采用单只主耳连抛两次凑齐一卦；若想体验双杯同时抛出，可在上方「双耳声学感知实验室」完成一次垫面校准后开启「双耳同抛」。")
                        Text("3. 请务必朝枕头、被子或柔软沙发轻抛，保护耳机硬件。")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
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
