import SwiftUI

/// 设置页（从扫描页右上角齿轮进入）。
struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("识别引擎", selection: $settings.engineMode) {
                        ForEach(SettingsStore.EngineMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    LabeledContent("说明", value: settings.engineMode.caption)
                } header: {
                    Text("识别")
                } footer: {
                    Text("本机识别用 Apple Vision 在手机上离线完成，免费且不出图；云端识别调用视觉大模型，召回更高但需要联网和 API Key。")
                }

                if settings.engineMode == .cloud {
                    Section {
                        TextField("接口地址", text: $settings.cloudBaseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        SecureField("API Key", text: $settings.cloudAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("模型名", text: $settings.cloudModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Toggle("图片放在文字前面", isOn: $settings.cloudImageFirst)
                    } header: {
                        Text("云端配置")
                    } footer: {
                        Text("支持 MiniMax 与 OpenAI 兼容接口。Key 只存在本机。")
                    }
                }

                Section("扫描") {
                    Picker("扫描间隔", selection: $settings.intervalSec) {
                        ForEach(SettingsStore.intervalOptions, id: \.self) { sec in
                            Text("\(sec) 秒").tag(sec)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("命中后语音播报", isOn: $settings.voiceEnabled)
                }

                Section {
                    LabeledContent("目标取件码", value: settings.target.isEmpty ? "未设置" : settings.target)
                    LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                } header: {
                    Text("关于")
                } footer: {
                    Text("取件码固定 4 位数字。换码请说「查询 + 取件码」，避免驿站广播误改目标。")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
