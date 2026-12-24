import Foundation

/// macOS has no public way to check the System Audio Recording permission. It matters, because without
/// it a tap silences the app it is on and delivers nothing to play back.
enum Permission {
    case granted, denied, unknown

    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW)
    private static let service = "kTCCServiceAudioCapture" as CFString

    static var current: Permission {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
        guard let symbol = dlsym(tcc, "TCCAccessPreflight") else { return .denied }
        return switch unsafeBitCast(symbol, to: Preflight.self)(service, nil) {
        case 0: .granted
        case 1: .denied
        default: .unknown
        }
    }

    static func request(_ done: @escaping @MainActor () -> Void) {
        typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
        guard let symbol = dlsym(tcc, "TCCAccessRequest") else { return }
        unsafeBitCast(symbol, to: Request.self)(service, nil) { _ in DispatchQueue.main.async { done() } }
    }
}
