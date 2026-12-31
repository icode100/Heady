import Foundation
import CoreAudio
import SoundDSP

private func property<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T,
                         pid: pid_t? = nil) -> T? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size), result = initial, process = pid ?? 0
    let error = withUnsafeMutablePointer(to: &result) { data in
        AudioObjectGetPropertyData(id, &addr, pid == nil ? 0 : UInt32(MemoryLayout<pid_t>.size),
                                   &process, &size, data)
    }
    return error == noErr ? result : nil
}

struct Output: Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let rate: Double

    static func current() -> Output? {
        guard let id = property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, UInt32(0)), id != 0,
              let uid = property(id, kAudioDevicePropertyDeviceUID, Optional<Unmanaged<CFString>>.none) ?? nil,
              let name = property(id, kAudioObjectPropertyName, Optional<Unmanaged<CFString>>.none) ?? nil,
              let rate = property(id, kAudioDevicePropertyNominalSampleRate, 0.0) else { return nil }
        return Output(id: id, uid: uid.takeRetainedValue() as String, name: name.takeRetainedValue() as String, rate: rate)
    }

    func matches(_ name: String, _ address: String) -> Bool {
        let clean = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let mac = clean(address)
        if mac.count == 12 && clean(uid).contains(mac) { return true }
        return !name.isEmpty && clean(name) == clean(self.name)
    }
}

private struct AudioFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// A private, device-specific tap. Never change the user's default route.
final class MacEQ {
    private var tap: AudioObjectID = 0
    private var aggregate: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    private var filter: OpaquePointer?
    private var watchdog: Timer?
    var onStop: ((String) -> Void)?
    var active: Bool { proc != nil }

    func start(output: Output, gains: [Float]) throws {
        stop()
        var success = false
        defer { if !success { stop() } }
        guard let filter = HeadyCreate(output.rate) else {
            throw AudioFailure("Switch to stereo playback and close any call using the headset mic.")
        }
        self.filter = filter
        update(gains)
        let pid = property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyTranslatePIDToProcessObject,
                           UInt32(0), pid: getpid()) ?? 0
        let desc = CATapDescription()
        desc.name = "Heady EQ"
        desc.isPrivate = true
        desc.isExclusive = true
        desc.isMixdown = false
        desc.processes = pid == 0 ? [] : [pid]
        desc.deviceUID = output.uid
        desc.stream = 0
        desc.muteBehavior = .mutedWhenTapped
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr else {
            throw AudioFailure("Allow Heady in Privacy & Security → Screen & System Audio Recording, then retry.")
        }
        guard let format = property(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()),
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame == 2 else {
            throw AudioFailure("This output needs stereo playback for Mac EQ.")
        }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Heady EQ",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true]]
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate) == noErr,
              Output.current() == output,
              AudioDeviceCreateIOProcID(aggregate, { HeadyRender($0,$1,$2,$3,$4,$5,$6) }, UnsafeMutableRawPointer(filter), &proc) == noErr,
              AudioDeviceStart(aggregate, proc) == noErr else {
            throw AudioFailure("Mac EQ couldn’t start. Check System Audio Recording access and the selected output.")
        }
        success = true
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, let f = self.filter else { return }
            guard !HeadyInvalidFormat(f), Output.current() == output else {
                self.stop()
                self.onStop?("Mac EQ stopped because the audio output or format changed.")
                return
            }
        }
    }
    func update(_ gains: [Float]) {
        if let filter, gains.count == 5 { HeadyGains(filter, gains) }
    }
    func stop() {
        watchdog?.invalidate()
        watchdog = nil
        if let proc {
            AudioDeviceStop(aggregate, proc)
            AudioDeviceDestroyIOProcID(aggregate, proc)
            self.proc = nil
        }
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
        if let filter { HeadyDestroy(filter); self.filter = nil }
    }
    deinit { stop() }
}
