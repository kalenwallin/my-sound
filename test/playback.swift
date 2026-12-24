// Plays a quiet tone from another process, turns it down with the real engine and measures what comes out.
// Run with test/playback.sh, which gives it MySound's identity so it has the audio permission.
import AppKit
import CoreAudio

/// Measures the level of what some processes play.
final class Meter {
    private var tap = AudioObjectID(0), device = AudioObjectID(0)
    private var proc: AudioDeviceIOProcID?
    private let sums = UnsafeMutablePointer<Double>.allocate(capacity: 2)

    init(_ description: CATapDescription) throws {
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap), "Meter tap")
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Meter", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "Meter device")
        let sums = sums
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, _, _ in
            guard let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last,
                  let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            let count = Int(buffer.mDataByteSize) / 4
            for index in 0..<count { sums[0] += Double(data[index] * data[index]) }
            sums[1] += Double(count)
        }, "Meter")
        try check(AudioDeviceStart(device, proc), "Meter start")
    }

    func level(after settle: Double = 0.6, over time: Double = 1) -> Double {
        Thread.sleep(forTimeInterval: settle)
        sums[0] = 0
        sums[1] = 0
        Thread.sleep(forTimeInterval: time)
        return sums[1] == 0 ? 0 : (sums[0] / sums[1]).squareRoot()
    }

    deinit {
        AudioDeviceStop(device, proc)
        if let proc { AudioDeviceDestroyIOProcID(device, proc) }
        AudioHardwareDestroyAggregateDevice(device)
        AudioHardwareDestroyProcessTap(tap)
    }
}

@main
struct EngineTest {
    static var lines: [String] = []

    static func expect(_ ok: Bool, _ name: String, _ detail: String) { lines.append("\(ok ? "ok   " : "FAIL ") \(name) (\(detail))") }

    static func object(for pid: pid_t) -> AudioObjectID? {
        AudioObjectID.system.values(Property(kAudioHardwarePropertyProcessObjectList))
            .first { $0.value(Property(kAudioProcessPropertyPID), as: pid_t.self) == pid }
    }

    static func main() {
        let work = CommandLine.arguments[1]
        let player = Process()
        do {
            guard Permission.current == .granted else { throw AudioError(action: "Audio permission", status: -1) }
            player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            player.arguments = ["\(work)/tone.wav"]
            try player.run()
            Thread.sleep(forTimeInterval: 0.7)
            guard let source = object(for: player.processIdentifier) else { throw AudioError(action: "Finding the player", status: -1) }
            let output = AudioObjectID.system.value(Property(kAudioHardwarePropertyDefaultOutputDevice), as: AudioObjectID.self)!
            let uid = output.string(Property(kAudioDevicePropertyDeviceUID))!

            let original = try Meter(CATapDescription(stereoMixdownOfProcesses: [source])).level()
            expect(original > 0.01, "the tone is playing", "\(original)")

            let engine = Engine { problem in if let problem { lines.append("FAIL  \(problem)") } }
            func apply(_ gain: Float, playing: Bool = true) {
                engine.apply(["test": Plan(processes: [source], gain: gain, playing: playing)], output: uid)
            }
            apply(0.25)
            Thread.sleep(forTimeInterval: 0.8)
            guard let me = object(for: getpid()) else { throw AudioError(action: "Finding MySound's sound", status: -1) }
            let mine = try Meter(CATapDescription(stereoMixdownOfProcesses: [me]))
            for gain in [0.25, 0.64, 0, 1] as [Float] {
                apply(gain)
                let ratio = mine.level() / original
                expect(abs(ratio - Double(gain)) < 0.03, "gain \(gain)", "measured \(ratio)")
            }
            apply(1, playing: false)
            let released = mine.level(after: 1)
            expect(released == 0, "an app at full volume is handed back once quiet", "\(released)")
            engine.stop()
        } catch { lines.append("FAIL  \(error.localizedDescription)") }
        player.terminate()
        try? (lines.joined(separator: "\n") + "\ndone\n").write(toFile: "\(work)/result.txt", atomically: true, encoding: .utf8)
    }
}
