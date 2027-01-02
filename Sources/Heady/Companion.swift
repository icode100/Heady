import AppKit
import Combine
import CoreBluetooth
import HeadyKit
import IOBluetooth

struct Accessory: Equatable, Identifiable {
    let id: String
    let name: String
    let profile: Profile
    let connected: Bool

    static let previews = ["CMF Headphone Pro", "Galaxy Buds Core", "CMF Buds Pro 2", "Nothing Headphone (1)", "Nothing Headphone (1) Pro", "Nothing Ear", "Galaxy Buds3", "Galaxy Buds4", "OnePlus Buds 3", "OnePlus Buds 4", "OnePlus Nord Buds 2", "OnePlus Nord Buds 3 Pro", "OnePlus Nord Buds 3r", "OnePlus Nord Buds 4 Pro", "Noise ALT Buds", "Noise Master Buds", "Noise Master Buds Open"].map {
        Accessory(id: "Preview " + $0, name: $0, profile: Profile.identify($0)!, connected: true)
    }
}

@MainActor final class Companion: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var devices: [Accessory] = []
    @Published private(set) var current: Accessory?
    @Published private(set) var status = Status()
    @Published private(set) var bluetooth: CBManagerState = .unknown
    @Published private(set) var busy = false
    @Published private(set) var connecting = false
    @Published private(set) var preview = false
    @Published private(set) var notice: String?
    @Published private(set) var linkConfirmation: LinkConfirmation?
    @Published private(set) var eqEnabled = false
    @Published var gains: [Float] = [0,0,0,0,0] {
        didSet {
            if !preview {
                eq.update(gains)
                if let current { UserDefaults.standard.set(gains, forKey: "gains." + current.id) }
            }
        }
    }
    @Published private(set) var canRestore = false
    @Published private(set) var isOutput = false
    private let eq = MacEQ()
    private var manager: CBCentralManager?
    private var link: Link?
    private var session = Session(.generic)
    private var systemBattery = Battery()
    private var revision = UUID()
    private var lastProfileRead = Date.distantPast
    private var lastAttempt = Date.distantPast
    private var timer: Timer?
    private var pending: Change?
    private var timeout: Task<Void, Never>?
    private var setupTimeout: Task<Void, Never>?
    private var preferred: String?
    private var visible = false
    private var store: UserDefaults { .standard }
    private var backupKey: String { "gestures." + (current?.id ?? "") }
    var profile: Profile {
        if !preview, current?.profile.isOnePlus == true && session.profile.isOnePlus { return session.profile }
        return current?.profile ?? .generic
    }
    var presets: [Preset] { preview ? profile.presets : session.presets }
    var overrideName: String? { current.flatMap { store.string(forKey: "model." + $0.id) } }
    var hasOnePlusLink: Bool { current.map { OnePlusGatt.bindings[$0.id] != nil } ?? false }
    func confirmLink(_ request: LinkConfirmation) {
        guard !preview, !busy, current?.id == request.address,
              linkConfirmation == request, let link else { return }
        linkConfirmation = nil
        connecting = true
        link.confirm(request)
    }
    func forgetLink() {
        guard !preview, !busy, let current, hasOnePlusLink else { return }
        link?.stop()
        OnePlusGatt.bindings.removeValue(forKey: current.id)
        scan(force: true)
    }
    var canSetGalaxyDefaults: Bool { link?.ready == true && session.canSetGalaxyDefaults }
    var controlService: ControlService? {
        guard let link else { return nil }
        return Link.family(of: link.device)
    }
    func setModel(_ name: String?) {
        guard let current, !preview, !busy else { return }
        let key = "model." + current.id
        if let name { store.set(name, forKey: key) } else { store.removeObject(forKey: key) }
        objectWillChange.send()
        preferred = current.id
        scan(force: true)
    }
    var active: Bool { current?.connected == true }
    var deviceList: [Accessory] { preview ? Accessory.previews : devices }
    var battery: Battery { status.battery.empty ? systemBattery : status.battery }
    var powerText: String? {
        guard !preview, active, let level = battery.minimum else { return nil }
        return "\(level)%"
    }
    var permissionNeeded: Bool { bluetooth == .unauthorized || CBManager.authorization == .denied }
    var firstUse: Bool { manager == nil && CBManager.authorization == .notDetermined }

    func start() {
        eq.onStop = { [weak self] reason in
            self?.eqEnabled = false
            self?.notice = reason
        }
        if CBManager.authorization != .notDetermined { allowBluetooth() }
        schedule()
    }
    func allowBluetooth() {
        if manager == nil {
            manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            objectWillChange.send()
        } else { refresh() }
    }
    func show(_ visible: Bool) {
        self.visible = visible
        if visible { scan() }
        schedule()
    }
    private func schedule() {
        timer?.invalidate()
        let interval: TimeInterval = visible ? 4 : 20
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scan() }
        }
        timer?.tolerance = interval * 0.2
    }
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            bluetooth = manager?.state ?? .unknown
            if preview { return }
            if bluetooth == .poweredOn { scan() }
            else { detach(); devices = []; current = nil }
        }
    }
    func bluetoothSettings() {
        let pane = permissionNeeded ? "com.apple.preference.security?Privacy_Bluetooth" : "com.apple.BluetoothSettings"
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
    func refresh() {
        if preview || busy { return }
        scan(force: true)
    }
    func select(_ device: Accessory) {
        if preview { simulate(device); return }
        preferred = device.id
        store.set(device.id, forKey: "preferred")
        scan(force: true)
    }
    private func scan(force: Bool = false) {
        guard !preview, bluetooth == .poweredOn else { return }
        let output = Output.current()
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        var found = [Accessory]()
        for d in paired {
            guard let id = d.addressString, let name = d.name, !name.isEmpty else { continue }
            let service = Link.family(of: d)
            let profile = Profile.resolve(name, service: service, override: store.string(forKey: "model." + id))
            guard profile != nil || d.deviceClassMajor == 4 else { continue }
            let connected = d.isConnected() || output?.matches(name, id) == true || (link?.ready == true && current?.id == id)
            found.append(Accessory(id: id, name: name, profile: profile ?? .generic, connected: connected))
        }
        found.sort { a,b in
            if a.connected != b.connected { return a.connected }
            if (a.profile == .generic) != (b.profile == .generic) { return a.profile != .generic }
            return a.name < b.name
        }
        if found != devices { devices = found }
        let saved = store.string(forKey: "preferred")
        let selected = found.first { $0.id == preferred && $0.connected }
            ?? found.first { $0.connected && output?.matches($0.name, $0.id) == true }
            ?? found.first { $0.id == saved && $0.connected }
            ?? found.first { $0.connected }
            ?? found.first { $0.id == preferred || $0.id == saved } ?? found.first
        let changed = selected != current
        if changed {
            detach()
            current = selected
            if let selected {
                let saved = store.array(forKey: "gains." + selected.id) as? [NSNumber]
                gains = saved?.count == 5 ? saved!.map(\.floatValue) : [0,0,0,0,0]
            }
        }
        guard let selected, selected.connected, let device = paired.first(where: { $0.addressString == selected.id }) else { return }
        let matches = output?.matches(selected.name, selected.id) == true
        if matches != isOutput { isOutput = matches }
        if force || changed || (link == nil && Date().timeIntervalSince(lastAttempt) > 60 && !profile.batteryOnly) {
            if force && link?.ready == true && status != Status() && !session.needsGalaxySettings && !profile.isOnePlus {
                notice = nil
                link?.send(session.queries)
            } else {
                attach(device, fresh: force || !changed)
            }
        }
        if force || (status.battery.empty && Date().timeIntervalSince(lastProfileRead) > 60) {
            readSystemBattery(selected)
        }
    }
    private func readSystemBattery(_ device: Accessory) {
        let token = revision
        lastProfileRead = Date()
        Task {
            let battery = await Task.detached(priority: .utility) {
                let tool = Process(), pipe = Pipe()
                tool.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
                tool.arguments = ["SPBluetoothDataType","-json","-timeout","6"]
                tool.standardOutput = pipe
                tool.standardError = FileHandle.nullDevice
                do { try tool.run() } catch { return Battery() }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                tool.waitUntilExit()
                return SystemBattery.read(data, address: device.id, name: device.name)
            }.value
            guard token == revision else { return }
            systemBattery = battery
            objectWillChange.send()
        }
    }
    private func attach(_ device: IOBluetoothDevice, fresh: Bool = false, useGatt: Bool = false) {
        setupTimeout?.cancel()
        link?.stop()
        linkConfirmation = nil
        lastAttempt = Date()
        notice = nil
        session = Session(current?.profile ?? .generic)
        status = Status()
        connecting = !profile.batteryOnly
        let connection = Link(device: device, profile: profile)
        link = connection
        connection.onConfirmation = { [weak self, weak connection] request in
            guard let self, let connection, link === connection, current?.id == request.address else { return }
            connecting = false
            linkConfirmation = request
        }
        connection.onOpen = { [weak self] in self?.readSettings() }
        connection.onPacket = { [weak self] packet in self?.receive(packet) }
        connection.onWriteTimeout = { [weak self] in
            guard let self else { return }
            finish(false)
            link?.send(session.queries)
        }
        connection.onError = { [weak self, weak connection] reason in
            guard let self, let connection, link === connection else { return }
            if !connection.overloaded && profile.isOnePlus && connecting && !connection.viaGatt && !busy && status == Status() {
                attach(connection.device, useGatt: true)
                return
            }
            link?.stop()
            link = nil
            linkConfirmation = nil
            if connection.overloaded { lastAttempt = .distantFuture }
            connecting = false
            setupTimeout?.cancel()
            timeout?.cancel()
            busy = false
            pending = nil
            status = Status()
            if !profile.batteryOnly { notice = reason }
        }
        connection.start(fresh: fresh, useGatt: useGatt)
    }

    private func readSettings() {
        setupTimeout?.cancel()
        guard !profile.batteryOnly else { return }
        setupTimeout = Task { [weak self] in
            guard let self else { return }
            // Let the initial OnePlus notification burst finish. Requests from
            // the buds (notably the Nord time request) are answered immediately.
            if profile.isOnePlus { try? await Task.sleep(for: .milliseconds(750)) }
            guard !Task.isCancelled else { return }
            link?.send(session.handshake)
            let attempts = profile.isOnePlus ? 4 : 2
            for pass in 0..<attempts {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, connecting, !busy else { return }
                if pass+1 < attempts {
                    if session.needsGalaxySettings {
                        link?.send([Packet(136,[1,1,34])] + session.queries)
                    } else { link?.send(session.queries) }
                }
            }
            if profile.isOnePlus, let link, !link.viaGatt, status == Status() {
                attach(link.device, useGatt: true)
                return
            }
            connecting = false
            if session.needsGalaxySettings {
                notice = "Waiting for Galaxy Buds settings. Close other Buds apps, then click Refresh to reconnect."
            } else if profile.isOnePlus {
                notice = "Some OnePlus settings haven’t arrived. Check Devices → Device Model, close HeyMelody and click Refresh."
            } else if status.mode == nil && status.preset == nil {
                notice = "No settings received. Close the phone companion app and click Refresh."
            }
        }
    }

    private func receive(_ packet: Packet) {
        let replies = session.receive(packet)
        link?.send(replies, priority: packet.code & 0xff00 == 0x0500 || profile.isGalaxy)
        guard preview || link?.ready == true else { return }
        status = session.status
        if profile.isOnePlus, packet.code == 0x8404, packet.data.first == 0x0e, pending != nil {
            finish(false)
            notice = "Put an earbud in before changing noise control."
        }
        if !session.needsGalaxySettings && !session.needsOnePlusSettings &&
            (status.mode != nil || status.preset != nil || status.touch != nil) {
            connecting = false
            if notice?.hasPrefix("Waiting for Galaxy") == true || notice?.hasPrefix("Some OnePlus settings") == true {
                notice = nil
            }
        }
        canRestore = store.data(forKey: backupKey) != nil
        if let change = pending, change.confirmed(by: status) {
            if case .touch(true) = change, profile.mapsGestures {
                guard !backup.isEmpty, backup.allSatisfy(session.gestures.contains) else { return }
                store.removeObject(forKey: backupKey)
                canRestore = false
            }
            finish(true)
        }
    }
    private var backup: [Gesture] {
        guard let data = store.data(forKey: backupKey) else { return [] }
        return (try? JSONDecoder().decode([Gesture].self, from: data)) ?? []
    }

    func apply(_ change: Change) {
        guard !busy else { return }
        if preview {
            switch change {
            case .mode(let m): status.mode = m
            case .preset(let p): status.preset = p
            case .touch(let on): status.touch = on
            case .latency(let on): status.lowLatency = on
            }
            return
        }
        guard link?.ready == true else { return }
        let commands = session.writes(change, restoring: backup)
        guard !commands.isEmpty else { return }
        if case .touch(false) = change, profile.mapsGestures, backup.isEmpty {
            guard let saved = try? JSONEncoder().encode(session.gestures) else { return }
            store.set(saved, forKey: backupKey)
            canRestore = true
        }
        notice = nil
        busy = true
        pending = change
        link?.send(commands)
        guard busy else { return }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            link?.send(session.queries)
            try? await Task.sleep(for: .seconds(4 + commands.count*(profile.isOnePlus ? 4 : 2)))
            if !Task.isCancelled { finish(false) }
        }
    }
    private func finish(_ success: Bool) {
        timeout?.cancel()
        busy = false
        pending = nil
        if !success { notice = "Change unconfirmed. Refresh to read the current settings." }
    }
    func setEQ(_ on: Bool) {
        if preview { eqEnabled = on; return }
        notice = nil
        if !on { eq.stop(); eqEnabled = false; return }
        guard let current, active, let output = Output.current(), output.matches(current.name,current.id) else {
            notice = "Select these headphones as the Mac sound output first."
            return
        }
        do { try eq.start(output: output, gains: gains); eqEnabled = true }
        catch { eqEnabled = false; notice = error.localizedDescription }
    }

    func detach() {
        revision = UUID()
        timeout?.cancel()
        setupTimeout?.cancel()
        link?.stop()
        link = nil
        linkConfirmation = nil
        eq.stop()
        eqEnabled = false
        status = Status()
        connecting = false
        isOutput = false
        systemBattery = Battery()
        lastProfileRead = .distantPast
        notice = nil
        busy = false
        pending = nil
        canRestore = false
    }
    func simulate(_ device: Accessory) {
        detach()
        preview = true
        current = device
        isOutput = true
        gains = [3,2,0,1,2]
        status.battery = profile.single ? Battery(device: Charge(82)) :
            Battery(left: Charge(88),right: Charge(76),box: Charge(52))
        if !profile.batteryOnly {
            status.mode = profile.modes.contains(.anc) ? .anc : profile.modes.first
            status.preset = profile.presets.first?.id
            if case .nothing = profile { status.lowLatency = false }
            if case .galaxy = profile { status.touch = true }
            if profile.mapsGestures { status.touch = true; canRestore = true }
        }
    }
    #if DEBUG
    /// Feed the real selection, stream decoder and panel state without pairing hardware.
    func replay(name: String, service: ControlService?, packets: [Packet]) {
        guard let kind = Profile.resolve(name, service: service) else { fatalError("Unrecognized test device") }
        detach()
        preview = true
        current = Accessory(id: "Replay", name: name, profile: kind, connected: true)
        session = Session(kind)
        var wire = Frames(kind)
        for packet in packets {
            let bytes = wire.encode(packet)!.bytes
            for byte in bytes { for event in wire.receive([byte]) { receive(event) } }
        }
    }
    #endif
    func leavePreview() {
        detach()
        preview = false
        current = nil
        scan()
    }
}
