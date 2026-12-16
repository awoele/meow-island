import AudioToolbox
import AppKit
import Combine
import CoreAudio
import IOKit.ps

struct BatteryInfo: Equatable {
    var level: Int
    var charging: Bool
    var pluggedIn: Bool
    var charged: Bool
    var present: Bool
}

enum SystemEvent {
    case pluggedIn(Int)
    case unplugged(Int)
    case fullyCharged
    case lowBattery(Int)
    case volume(Float, muted: Bool)
    case outputDevice(name: String, headphones: Bool)
}

/// Battery, volume and audio device monitoring through public IOKit and CoreAudio APIs.
@MainActor
final class SystemMonitor: ObservableObject {
    @Published private(set) var battery = BatteryInfo(level: 100, charging: false, pluggedIn: true, charged: false, present: false)
    @Published private(set) var volume: Float = 0.5
    @Published private(set) var muted = false
    @Published private(set) var outputName = ""
    @Published private(set) var headphones = false

    var onEvent: ((SystemEvent) -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var listenedDevice: AudioDeviceID = 0
    private var suppressVolumeUntil = Date().addingTimeInterval(2)
    private var warnedLow = false
    private let queue = DispatchQueue(label: "meowisland.audio")

    init() {
        guard !UIReview.isEnabled else { return }
        battery = Self.readBattery()
        installBatteryWatcher()
        refreshOutputDevice(announce: false)
        installAudioWatchers()
    }

    // MARK: Battery

    private func installBatteryWatcher() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<SystemMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.batteryChanged() }
        }, context)?.takeRetainedValue() else { return }
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    private func batteryChanged() {
        let old = battery
        let new = Self.readBattery()
        guard new != old else { return }
        battery = new
        guard new.present else { return }
        if new.pluggedIn && !old.pluggedIn { onEvent?(.pluggedIn(new.level)) }
        if !new.pluggedIn && old.pluggedIn { onEvent?(.unplugged(new.level)) }
        if new.pluggedIn && (new.charged || new.level >= 100) && !(old.charged || old.level >= 100) { onEvent?(.fullyCharged) }
        if !new.pluggedIn && new.level <= 20 && !warnedLow {
            warnedLow = true
            onEvent?(.lowBattery(new.level))
        }
        if new.pluggedIn || new.level > 25 { warnedLow = false }
    }

    var isLowBattery: Bool { battery.present && !battery.pluggedIn && battery.level <= 20 }

    static func readBattery() -> BatteryInfo {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return BatteryInfo(level: 100, charging: false, pluggedIn: true, charged: false, present: false)
        }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (info[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let current = info[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = max(1, info[kIOPSMaxCapacityKey] as? Int ?? 100)
            let state = info[kIOPSPowerSourceStateKey] as? String
            return BatteryInfo(
                level: Int((Double(current) / Double(maximum) * 100).rounded()),
                charging: info[kIOPSIsChargingKey] as? Bool ?? false,
                pluggedIn: state == kIOPSACPowerValue,
                charged: info[kIOPSIsChargedKey] as? Bool ?? false,
                present: true
            )
        }
        return BatteryInfo(level: 100, charging: false, pluggedIn: true, charged: false, present: false)
    }

    // MARK: Audio

    private func installAudioWatchers() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshOutputDevice(announce: true) } }
        }
    }

    private func refreshOutputDevice(announce: Bool) {
        let device = Self.defaultOutputDevice()
        guard device != 0 else { return }
        if device != listenedDevice {
            listenedDevice = device
            for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
                if AudioObjectHasProperty(device, &address) {
                    AudioObjectAddPropertyListenerBlock(device, &address, queue) { [weak self] _, _ in
                        DispatchQueue.main.async { MainActor.assumeIsolated { self?.volumeChanged(device) } }
                    }
                }
            }
        }
        let name = Self.deviceName(device)
        let isHeadphones = Self.isHeadphones(device, name: name)
        let changed = name != outputName
        outputName = name
        headphones = isHeadphones
        volume = Self.volume(device)
        muted = Self.muted(device)
        if announce && changed {
            suppressVolumeUntil = Date().addingTimeInterval(1.2)
            onEvent?(.outputDevice(name: name, headphones: isHeadphones))
        }
    }

    private func volumeChanged(_ device: AudioDeviceID) {
        guard device == listenedDevice else { return }
        let newVolume = Self.volume(device)
        let newMuted = Self.muted(device)
        let changed = abs(newVolume - volume) > 0.004 || newMuted != muted
        volume = newVolume
        muted = newMuted
        if changed && Date() > suppressVolumeUntil { onEvent?(.volume(newVolume, muted: newMuted)) }
    }

    static func defaultOutputDevice() -> AudioDeviceID {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }

    static func deviceName(_ device: AudioDeviceID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let value = name?.takeRetainedValue() else { return "扬声器" }
        return value as String
    }

    static func isHeadphones(_ device: AudioDeviceID, name: String) -> Bool {
        var transport = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport)
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE { return true }
        var source = UInt32(0)
        var sourceAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(device, &sourceAddress, 0, nil, &size, &source) == noErr, source == 0x6864706E { return true } // 'hdpn'
        let lower = name.lowercased()
        return lower.contains("airpods") || lower.contains("耳机") || lower.contains("headphone") || lower.contains("beats")
    }

    static func volume(_ device: AudioDeviceID) -> Float {
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(device, &address), AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr { return value }
        address.mSelector = kAudioDevicePropertyVolumeScalar
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr { return value }
        return 0.5
    }

    static func muted(_ device: AudioDeviceID) -> Bool {
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address) else { return false }
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return value != 0
    }
}
