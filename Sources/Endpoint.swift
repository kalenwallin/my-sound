import AppKit
import CoreAudio

struct Device: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
}

/// The output, input or sound effects of the Mac: which device it uses, and how loud it is.
@MainActor
final class Endpoint: ObservableObject {
    enum Kind: String, CaseIterable { case output, input, effects }

    let kind: Kind
    @Published private(set) var devices: [Device] = []
    @Published private(set) var device: AudioObjectID = 0
    /// Nil if the device has no volume control, like most HDMI displays.
    @Published private(set) var volume: Float?
    @Published private(set) var muted = false

    var deviceChanged: () -> Void = {}
    private var systemListeners: [Listener] = []
    private var deviceListeners: [Listener] = []
    private var observer: NSObjectProtocol?

    var title: String {
        switch kind {
        case .output: "Output"
        case .input: "Input"
        case .effects: "Sound Effects"
        }
    }

    private var scope: AudioObjectPropertyScope {
        kind == .input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
    }

    private var selection: Property {
        switch kind {
        case .output: Property(kAudioHardwarePropertyDefaultOutputDevice)
        case .input: Property(kAudioHardwarePropertyDefaultInputDevice)
        case .effects: Property(kAudioHardwarePropertyDefaultSystemOutputDevice)
        }
    }

    private var muteProperty: Property { Property(kAudioDevicePropertyMute, scope) }
    /// The volume to go back to where muting means turning it down to zero.
    private var volumeKey: String { "volumeBeforeMute.\(kind.rawValue)" }

    init(_ kind: Kind) {
        self.kind = kind
        systemListeners = [
            Listener(.system, selection) { [weak self] in self?.refreshDevice() },
            Listener(.system, Property(kAudioHardwarePropertyDevices)) { [weak self] in self?.refreshDevices() },
        ]
        if kind == .effects {
            observer = DistributedNotificationCenter.default().addObserver(
                forName: .init("com.apple.sound.settingsChangedNotification"), object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshLevel() } }
        }
        refreshDevices()
        refreshDevice()
    }

    func refreshLevel() {
        if kind == .effects {
            volume = AlertVolume.get()
            muted = volume == 0
        } else {
            volume = device.canSet(.volume(scope)) ? device.value(.volume(scope), as: Float.self) : nil
            muted = hasMute ? device.value(muteProperty, as: UInt32.self) == 1 : volume == 0
        }
    }

    func select(_ id: AudioObjectID) {
        AudioObjectID.system.set(selection, id)
    }

    func setVolume(_ new: Float) {
        volume = new
        write(new)
        if hasMute { if muted, new > 0 { setMute(false) } } else { muted = new == 0 }
    }

    func toggleMute() {
        if hasMute { return setMute(!muted) }
        guard let volume else { return }
        if volume > 0 {
            UserDefaults.standard.set(volume, forKey: volumeKey)
            setVolume(0)
        } else {
            let before = UserDefaults.standard.float(forKey: volumeKey)
            setVolume(before > 0 ? before : 0.5)
        }
    }

    var canMute: Bool { hasMute || volume != nil }

    private var hasMute: Bool { kind != .effects && device.canSet(muteProperty) }

    private func setMute(_ on: Bool) {
        if device.set(muteProperty, UInt32(on ? 1 : 0)) { muted = on }
    }

    private func write(_ volume: Float) {
        if kind == .effects { AlertVolume.set(volume) } else { device.set(.volume(scope), volume) }
    }

    private func refreshDevices() {
        devices = AudioObjectID.system.values(Property(kAudioHardwarePropertyDevices)).compactMap { id in
            // Leaves out the devices MySound plays apps through, and any other hidden ones.
            guard id.hasStreams(scope), id.value(Property(kAudioDevicePropertyIsHidden), as: UInt32.self) != 1,
                  id.string(Property(kAudioDevicePropertyDeviceUID))?.hasPrefix("com.kalenwallin.mysound.") != true,
                  let name = id.string(Property(kAudioObjectPropertyName)) else { return nil }
            return Device(id: id, name: name)
        }
    }

    private func refreshDevice() {
        device = AudioObjectID.system.value(selection) ?? 0
        deviceListeners = kind == .effects ? [] : [.volume(scope), muteProperty].map { property in
            Listener(device, property) { [weak self] in self?.refreshLevel() }
        }
        refreshLevel()
        deviceChanged()
    }
}

/// The volume of alerts and other sound effects. Only AppleScript can change it.
@MainActor
private enum AlertVolume {
    private static let reader = NSAppleScript(source: "alert volume of (get volume settings)")
    private static var pending: Float?

    static func get() -> Float? {
        if let pending { return pending }
        guard let result = reader?.executeAndReturnError(nil), result.descriptorType != typeNull else { return nil }
        return Float(result.int32Value) / 100
    }

    /// Dragging a slider sends many changes, so only the latest one is written.
    static func set(_ volume: Float) {
        let waiting = pending != nil
        pending = volume
        if waiting { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let volume = pending else { return }
            NSAppleScript(source: "set volume alert volume \(Int((volume * 100).rounded()))")?.executeAndReturnError(nil)
            pending = nil
        }
    }
}
