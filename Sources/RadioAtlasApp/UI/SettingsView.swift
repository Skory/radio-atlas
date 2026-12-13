import SwiftUI
import RadioAtlasCore

public struct SettingsView: View {
    @Bindable var store: AppStore

    public var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: Binding(
                    get: { store.appearance },
                    set: { store.setAppearance($0) }
                )) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Global Hotkeys & macOS Integration") {
                Toggle("Enable system-wide hotkeys", isOn: Binding(
                    get: { store.enableGlobalHotkeys },
                    set: { store.setEnableGlobalHotkeys($0) }
                ))

                if store.enableGlobalHotkeys {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(GlobalHotkeyAction.allCases) { action in
                            HStack {
                                Text(action.descriptionText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(action.shortcutLabel)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                Toggle("Show Menu Bar mini-player", isOn: Binding(
                    get: { store.showMenuBarPlayer },
                    set: { store.setShowMenuBarPlayer($0) }
                ))

                Toggle("Send notifications on stream disconnect", isOn: Binding(
                    get: { store.enableNotifications },
                    set: { store.setEnableNotifications($0) }
                ))
            }

            Section("Network & Cache") {
                Toggle("Allow Fake-IP DNS range (198.18.0.0/15)", isOn: Binding(
                    get: { store.allowFakeIP },
                    set: { store.setAllowFakeIP($0) }
                ))
                Text("Enable only when using a trusted TUN proxy that maps public hostnames to synthetic 198.18.x.x addresses.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Text("Cached stations: \(store.worldStations.count)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear Station & Artwork Cache") {
                        store.clearCaches()
                    }
                }
            }

            Section("About & Attribution") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Radio Atlas for macOS")
                        .font(.headline)
                    Text("Apache 2.0 License. Native SwiftUI & SceneKit port inspired by Omarchy Radio Atlas by Akshar Patel (MIT License).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Station directory by Radio Browser. Map data by Natural Earth (public domain).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 500)
    }
}
