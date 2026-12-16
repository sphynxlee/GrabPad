import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var shortcutLabel = "⌥Space"
    @Published var recording = false
    @Published var gestureEnabled = true
    @Published var gestureStatus = Copy.gestureOn
    @Published var loginEnabled = false
    @Published var loginDetail = ""
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var onRecord: () -> Void
    var onToggleGesture: (Bool) -> Void
    var onToggleLogin: (Bool) -> Void
    var onRescan: () -> Void
    var onReset: () -> Void
    var onShowLog: () -> Void

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(model.recording ? Copy.shortcutPrompt : model.shortcutLabel)
                    Spacer()
                    Button(model.recording ? Copy.shortcutWaiting : Copy.shortcutChange) { onRecord() }
                        .disabled(model.recording)
                }
            } header: {
                Text(Copy.shortcut)
            }
            Section {
                Toggle(Copy.gestureToggle, isOn: Binding(
                    get: { model.gestureEnabled },
                    set: { onToggleGesture($0) }
                ))
                Text(model.gestureStatus)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Toggle(Copy.login, isOn: Binding(
                    get: { model.loginEnabled },
                    set: { onToggleLogin($0) }
                ))
                if !model.loginDetail.isEmpty {
                    Text(model.loginDetail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Button(Copy.rescan) { onRescan() }
                Button(Copy.resetButton) { onReset() }
                Button(Copy.showLog) { onShowLog() }
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 480)
    }
}
