import SwiftUI
import HeadyKit
import ServiceManagement

// Keep the property wrapper on toolchains that also ship a State macro.
typealias LocalState<Value> = SwiftUI.State<Value>

struct Panel: View {
    @ObservedObject var app: Companion
    var checkForUpdates: () -> Void = {}
    @AppStorage("percent") private var percent = true
    @LocalState private var login = SMAppService.mainApp.status == .enabled
    @LocalState private var loginIssue = false
    @LocalState var editing = false
    @Environment(\.colorScheme) private var scheme
    private var tint: Color { scheme == .dark ? .foam : Color(red: 0.01, green: 0.46, blue: 0.37) }

    var body: some View {
        VStack(spacing: 15) {
            header
            if app.preview {
                HStack {
                    Image(systemName: "eye")
                    Text("Preview · Sample data").fontWeight(.medium)
                    Spacer()
                    Button("Exit") { app.leavePreview() }.buttonStyle(.link)
                }.font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if app.active {
                BatteryCard(app: app)
                if editing {
                    MacEditor(app: app)
                } else {
                    settings
                }
                if let notice = app.notice { hint(notice) }
                if !editing {
                    Divider()
                    Button { editing = true } label: {
                        HStack {
                            Image(systemName: "slider.horizontal.3").foregroundStyle(tint)
                            Text("Mac equalizer").fontWeight(.medium)
                            Spacer()
                            Text(app.eqEnabled ? "On" : "Off").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Adjust five EQ bands for audio playing on this Mac")
                }
            } else { empty }
            if loginIssue { hint("Check Login Items in System Settings. You may need to install Heady in Applications first.") }
        }
        .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 18)
        .frame(width: 366)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(tint)
        .onChange(of: app.current) { _,_ in editing = false }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if editing {
                Button { editing = false } label: {
                    Label("Back",systemImage: "chevron.left").fontWeight(.medium)
                }.buttonStyle(.plain)
            } else {
                HStack(spacing: 8) {
                    Mark()
                    Text("Heady").font(.system(size: 17, weight: .bold, design: .rounded))
                }
            }
            Spacer()
            if !app.deviceList.isEmpty {
                Menu {
                    ForEach(app.deviceList) { d in
                        Button {
                            app.select(d)
                        } label: {
                            Label(d.name + (d.connected ? "" : " · Offline"),
                                  systemImage: d == app.current ? "checkmark" : d.profile.single ? "headphones" : "earbuds")
                        }.disabled(!d.connected && app.active)
                    }
                    if !app.preview {
                        Divider()
                        if app.active { modelMenu }
                        if app.hasOnePlusLink {
                            Button("Forget OnePlus Link") { app.forgetLink() }.disabled(app.busy)
                        }
                        Button("Bluetooth Settings…") { app.bluetoothSettings() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Devices").font(.system(size: 12,weight: .medium))
                        Image(systemName: "chevron.down").font(.system(size: 9,weight: .bold))
                    }
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Choose a device")
            }
            if app.connecting || app.busy {
                ProgressView().controlSize(.small).frame(width: 20)
            } else if !app.preview && !app.firstUse {
                Button { app.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 20,height: 22) }
                    .buttonStyle(.plain).help("Refresh").accessibilityLabel("Refresh")
            }
            Menu {
                Button("Bluetooth Settings…") { app.bluetoothSettings() }
                Button("Sound Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                }
                Divider()
                Toggle("Show battery in menu bar", isOn: $percent)
                Toggle("Open at login", isOn: Binding(get: { login }, set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginIssue = SMAppService.mainApp.status == .requiresApproval
                    } catch { loginIssue = true }
                    login = SMAppService.mainApp.status == .enabled
                }))
                Divider()
                if app.preview { Button("Exit Preview") { app.leavePreview() } }
                else {
                    Menu("Preview a Device") {
                        ForEach(Accessory.previews) { d in Button(d.name) { app.simulate(d) } }
                    }.disabled(app.eqEnabled || app.busy)
                }
                Divider()
                Button("Check for Updates…", action: checkForUpdates)
                Button("Quit Heady") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More options")
        }.frame(height: 26)
    }

    private var modelMenu: some View {
        Menu("Device Model") {
            Button { app.setModel(nil) } label: {
                if app.overrideName == nil { Label("Automatic", systemImage: "checkmark") }
                else { Text("Automatic") }
            }
            Divider()
            ForEach(Profile.modelGroups.indices, id: \.self) { index in
                let group = Profile.modelGroups[index]
                Menu(group.0) {
                    ForEach(group.1, id: \.self) { name in
                        Button { app.setModel(name) } label: {
                            if app.overrideName == name { Label(name, systemImage: "checkmark") }
                            else { Text(name) }
                        }
                    }
                }.disabled(app.controlService.map { Profile.identify(group.1[0])?.family != $0 } ?? false)
            }
        }.disabled(app.busy)
    }

    private var empty: some View {
        let first = app.firstUse
        let off = app.bluetooth == .poweredOff
        let blocked = app.permissionNeeded
        let title = first ? "Connect your headphones" : blocked ? "Allow Bluetooth access" :
                    off ? "Bluetooth is off" : app.current?.name ?? "No headphones connected"
        let subtitle = first ? "Allow Bluetooth access to see paired headphones and control them from the menu bar." :
                       blocked ? "Turn on Bluetooth access for Heady in Privacy & Security, then reopen the app." :
                       off ? "Turn on Bluetooth to use your headphones." :
                       "Connect in Bluetooth Settings. Heady will pick up your headphones automatically."
        return VStack(spacing: 10) {
            HeadsetArt().padding(.bottom, 5)
            Text(title).font(.system(size: 19,weight: .semibold)).multilineTextAlignment(.center)
            Text(subtitle).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .lineSpacing(2).frame(maxWidth: 280).fixedSize(horizontal: false,vertical: true)
            Button {
                if first { app.allowBluetooth() } else { app.bluetoothSettings() }
            } label: {
                Text(first ? "Allow Bluetooth" : blocked ? "Open Privacy Settings" : "Open Bluetooth Settings")
                    .font(.system(size: 13,weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 36)
            }.buttonStyle(TileStyle(selected: true)).padding(.top, 7)
            Button("Try a preview") { app.simulate(Accessory.previews[0]) }
                .buttonStyle(.plain).foregroundStyle(tint).fontWeight(.medium).padding(.top, 4)
        }.padding(.vertical, 6)
    }

    @ViewBuilder private var settings: some View {
        if let request = app.linkConfirmation {
            VStack(alignment: .leading, spacing: 8) {
                Label("Confirm OnePlus controls", systemImage: "link").fontWeight(.semibold)
                Text("Make sure only your selected pair is connected. Heady will remember this link on this Mac.")
                Text("Device …\(request.address.suffix(5))  ·  Link …\(request.peripheral.uuidString.suffix(6))")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                HStack {
                    Button("Confirm this pair") { app.confirmLink(request) }.buttonStyle(.borderedProminent)
                    Button("Bluetooth Settings…") { app.bluetoothSettings() }.buttonStyle(.link)
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        if app.profile.batteryOnly {
            hint(app.profile == .noise ?
                 "Use Mac equalizer for sound tuning. Device settings like ANC and gestures still need Noise Audio on supported models." :
                 "Model not recognized. Choose Devices → Device Model if you renamed your headphones.")
        }
        if app.battery.empty && !app.connecting {
            hint("No battery reading yet. For earbuds, try opening the case.")
        }
        if app.connecting {
            Text("Reading device settings…").foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        if app.status.flat {
            hint("Turn off the Flat EQ switch on your headphones to use presets and ambient sound.")
        }
        if (app.status.mode != nil || app.profile.isGalaxy) && !app.profile.modes.isEmpty {
            let mode = app.status.mode
            VStack(alignment: .leading,spacing: 8) {
                HStack {
                    Text("Noise control").fontWeight(.semibold)
                    Spacer()
                    if mode == nil { Text("Not reported").foregroundStyle(.secondary).font(.caption) }
                }
                HStack(spacing: 6) {
                    ForEach(app.profile.modes, id: \.rawValue) { m in
                        Button { if m != mode { app.apply(.mode(m)) } } label: {
                            VStack(spacing: 5) {
                                Image(systemName: modeIcon(m)).font(.system(size: 16,weight: .medium)).frame(height: 19)
                                Text(m.name).font(.system(size: 12,weight: .medium))
                            }.frame(maxWidth: .infinity).frame(height: 55)
                        }.buttonStyle(TileStyle(selected: m == mode))
                            .accessibilityAddTraits(m == mode ? .isSelected : [])
                            .disabled(app.status.flat && m == .ambient)
                            .help(m == .anc ? "Active noise cancellation" : m.name)
                    }
                }
            }.disabled(app.busy || (mode == nil && !app.canSetGalaxyDefaults))
        }
        if (app.status.preset != nil || app.profile.isGalaxy) && !app.presets.isEmpty && !app.status.flat {
            let selected = app.status.preset
            VStack(alignment: .leading,spacing: 8) {
                HStack {
                    Text("Device EQ").fontWeight(.semibold)
                    Spacer()
                    if selected == nil { Text("Not reported").foregroundStyle(.secondary).font(.caption) }
                    else if app.status.advanced { Text("Advanced").foregroundStyle(.secondary) }
                    else if !app.presets.contains(where: { $0.id == selected }) {
                        Text("Device preset").foregroundStyle(.secondary)
                    }
                }
                let columns = app.presets.count == 4 ? 2 : 3
                let rows = (app.presets.count + columns-1) / columns
                ForEach(0..<rows, id: \.self) { i in
                    HStack(spacing: 6) {
                        ForEach(Array(app.presets.dropFirst(i*columns).prefix(columns))) { preset in
                            let chosen = !app.status.advanced && selected == preset.id
                            Button { if !chosen { app.apply(.preset(preset.id)) } } label: {
                                Text(preset.name).font(.system(size: 12,weight: .medium))
                                    .frame(maxWidth: .infinity).frame(height: 31)
                            }.buttonStyle(TileStyle(selected: chosen))
                                .accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                }
            }.disabled(app.busy || (selected == nil && !app.canSetGalaxyDefaults))
        }
        if app.profile.isGalaxy && app.status.touch == nil {
            HStack {
                Label("Touch controls", systemImage: "hand.tap").fontWeight(.medium)
                Spacer()
                Text("Waiting for settings").font(.caption)
            }.foregroundStyle(.secondary)
        }
        if app.status.touch != nil || app.status.lowLatency != nil {
            VStack(alignment: .leading,spacing: 11) {
                if let touch = app.status.touch {
                    if !app.profile.mapsGestures || touch || app.canRestore {
                        control(app.profile.touchName, icon: app.profile.single ? "button.horizontal" : "hand.tap",
                                value: touch, change: Change.touch)
                            .help(app.profile.isOnePlus ? "Save or restore single, double and triple taps. Holds, swipes and calls stay unchanged." :
                                  app.profile.mapsGestures ? "Save and disable assignable actions, or restore them from this Mac." : "Toggle gestures on your earbuds")
                    } else {
                        Text("No saved \(app.profile.touchName.lowercased()) to restore on this Mac.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let low = app.status.lowLatency {
                    control("Low latency", icon: "bolt", value: low, change: Change.latency)
                }
            }.disabled(app.busy)
        }
    }

    private func control(_ name: String, icon: String, value: Bool, change: @escaping (Bool) -> Change) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 17).foregroundStyle(.secondary)
            Text(name).fontWeight(.medium)
            Spacer()
            Toggle(name, isOn: Binding(get: { value }, set: { app.apply(change($0)) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color.sea)
        }
    }
    private func hint(_ text: String) -> some View {
        HStack(alignment: .top,spacing: 7) {
            Image(systemName: "info.circle")
            Text(text).fixedSize(horizontal: false,vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 12)).foregroundStyle(.secondary)
    }
    private func modeIcon(_ mode: Mode) -> String {
        switch mode {
        case .off: return "power"
        case .ambient: return "ear"
        case .anc: return "waveform.slash"
        case .adaptive: return "waveform.path.ecg"
        }
    }
}

struct MacEditor: View {
    @ObservedObject var app: Companion
    private let labels = ["80 Hz","250 Hz","1 kHz","4 kHz","12 kHz"]
    private let curves: [(String,[Float])] = [("Flat",[0,0,0,0,0]),("Bass",[5,3,0,0,1]),
                                             ("Voice",[-2,-1,3,2,0]),("Bright",[0,0,1,3,4])]
    var body: some View {
        VStack(alignment: .leading,spacing: 13) {
            HStack {
                Text("Mac equalizer").font(.system(size: 15,weight: .semibold))
                Spacer()
                Toggle("Mac equalizer", isOn: Binding(get: { app.eqEnabled }, set: app.setEQ))
                    .labelsHidden().toggleStyle(.switch).tint(Color.sea).disabled(!app.isOutput)
            }
            Text(app.isOutput ? "Processes audio locally while on. macOS requires System Audio Recording permission. No audio is saved." :
                 "Choose this device as your Mac’s sound output to enable EQ.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false,vertical: true)
            HStack(spacing: 6) {
                ForEach(curves.indices, id: \.self) { i in
                    Button { app.gains = curves[i].1 } label: {
                        Text(curves[i].0).font(.system(size: 12,weight: .medium)).frame(maxWidth: .infinity).frame(height: 29)
                    }.buttonStyle(TileStyle(selected: app.gains == curves[i].1))
                }
            }
            ForEach(labels.indices, id: \.self) { i in
                HStack {
                    Text(labels[i]).frame(width: 50, alignment: .leading)
                    Slider(value: $app.gains[i], in: -9...9,step: 1)
                        .accessibilityLabel(labels[i]).accessibilityValue("\(Int(app.gains[i])) decibels")
                    Text(String(format: "%+.0f dB",app.gains[i])).monospacedDigit().frame(width: 47, alignment: .trailing)
                }.font(.system(size: 12))
            }
        }
    }
}
