import CoreAudio
import Foundation

struct AudioError: LocalizedError {
    let action: String
    let status: OSStatus
    var errorDescription: String? { "\(action) failed (\(status))" }
}

func check(_ status: OSStatus, _ action: String) throws {
    if status != noErr { throw AudioError(action: action, status: status) }
}

/// An audio property of some object, such as the volume of a device.
struct Property {
    var address: AudioObjectPropertyAddress

    init(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        address = .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// The volume macOS itself shows for a device, whatever controls the hardware has.
    static func volume(_ scope: AudioObjectPropertyScope) -> Property { .init(0x766D_7663 /* vmvc */, scope) }
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    func value<T: BitwiseCopyable>(_ property: Property, as _: T.Type = T.self) -> T? {
        var address = property.address
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeTemporaryAllocation(of: T.self, capacity: 1) { buffer in
            let status = AudioObjectGetPropertyData(self, &address, 0, nil, &size, buffer.baseAddress!)
            return status == noErr && size == MemoryLayout<T>.size ? buffer[0] : nil
        }
    }

    func values(_ property: Property) -> [AudioObjectID] {
        var address = property.address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var result = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        // The list can shrink between the two calls.
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &result) == noErr else { return [] }
        return Array(result.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    func string(_ property: Property) -> String? {
        var address = property.address
        var size = UInt32(MemoryLayout<CFString?>.size)
        var result: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }

    func canSet(_ property: Property) -> Bool {
        var address = property.address
        var settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(self, &address, &settable) == noErr && settable.boolValue
    }

    @discardableResult
    func set<T: BitwiseCopyable>(_ property: Property, _ value: T) -> Bool {
        var address = property.address
        var value = value
        return AudioObjectSetPropertyData(self, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    /// Whether the device has streams in this direction.
    func hasStreams(_ scope: AudioObjectPropertyScope) -> Bool {
        !values(Property(kAudioDevicePropertyStreams, scope)).isEmpty
    }
}

/// Calls back on the main queue when a property changes, for as long as it is kept.
final class Listener {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init(_ object: AudioObjectID, _ property: Property, _ changed: @escaping @MainActor () -> Void) {
        self.object = object
        address = property.address
        block = { _, _ in MainActor.assumeIsolated(changed) }
        AudioObjectAddPropertyListenerBlock(object, &address, .main, block)
    }

    deinit { AudioObjectRemovePropertyListenerBlock(object, &address, .main, block) }
}
