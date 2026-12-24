import CoreAudio
import Foundation

/// What one app should sound like.
struct Plan: Equatable {
    var processes: [AudioObjectID]
    var gain: Float
    var playing: Bool
}

/// Loudness isn't linear, so half way on the slider is a quarter of the signal.
func gain(volume: Float, muted: Bool) -> Float { muted ? 0 : volume * volume }

/// Mixes stereo `input` into `output`, moving `gain` towards `target` in small steps so changes don't click.
/// Runs on the audio thread, so it can't allocate or lock.
func mix(_ input: UnsafePointer<Float>, channels inputs: Int, into output: UnsafeMutablePointer<Float>,
         channels outputs: Int, frames: Int, gain: inout Float, target: Float) {
    let step: Float = 1 / 1024
    for frame in 0..<frames {
        if gain != target { gain = gain < target ? min(target, gain + step) : max(target, gain - step) }
        let left = input[frame * inputs] * gain
        let right = inputs > 1 ? input[frame * inputs + 1] * gain : left
        if outputs == 1 {
            output[frame] += (left + right) / 2
        } else {
            output[frame * outputs] += left
            output[frame * outputs + 1] += right
        }
    }
}

/// Takes over the sound of one app: a tap silences it, and an aggregate device made of the tap and the
/// output device plays it back at another volume. Both disappear if MySound quits or crashes, which
/// puts the app back at full volume.
final class AppTap {
    let processes: [AudioObjectID]
    private let levels = UnsafeMutablePointer<Float>.allocate(capacity: 2) // Target and current.
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var running = false
    private var idleTimer: DispatchSourceTimer?

    var gain: Float {
        get { levels[0] }
        set { levels[0] = newValue }
    }

    init(processes: [AudioObjectID], gain: Float, output: String) throws {
        self.processes = processes
        levels[0] = gain
        levels[1] = gain
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "MySound"
        description.isPrivate = true
        description.muteBehavior = .muted
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), "Tapping the app")
            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "MySound",
                kAudioAggregateDeviceUIDKey: "com.kalenwallin.mysound.\(UUID().uuidString)",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceMainSubDeviceKey: output,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
                kAudioAggregateDeviceTapListKey: [
                    [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
                ],
            ]
            try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "Opening the output")
            let levels = levels
            try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, output, _ in
                let outputs = UnsafeMutableAudioBufferListPointer(output)
                for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
                // The tap comes after any inputs the output device has.
                guard let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last,
                      let from = source.mData?.assumingMemoryBound(to: Float.self), source.mNumberChannels > 0,
                      let first = outputs.first, let to = first.mData?.assumingMemoryBound(to: Float.self),
                      first.mNumberChannels > 0 else { return }
                let size = MemoryLayout<Float>.size
                let frames = min(Int(source.mDataByteSize) / size / Int(source.mNumberChannels),
                                 Int(first.mDataByteSize) / size / Int(first.mNumberChannels))
                mix(from, channels: Int(source.mNumberChannels), into: to, channels: Int(first.mNumberChannels),
                    frames: frames, gain: &levels[1], target: levels[0])
            }, "Preparing playback")
            ignoreInputs()
        } catch {
            close()
            throw error
        }
    }

    deinit {
        close()
        levels.deallocate()
    }

    func start() throws {
        idleTimer?.cancel()
        idleTimer = nil
        guard !running else { return }
        try check(AudioDeviceStart(device, proc), "Starting playback")
        running = true
    }

    func stop(after delay: TimeInterval, on queue: DispatchQueue) {
        guard running, idleTimer == nil else { return }
        // Strict, because App Nap can hold back other timers while the window is covered.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in self?.stop() }
        timer.activate()
        idleTimer = timer
    }

    func stop() {
        idleTimer?.cancel()
        idleTimer = nil
        guard running else { return }
        AudioDeviceStop(device, proc)
        running = false
    }

    private func close() {
        stop()
        if let proc { AudioDeviceDestroyIOProcID(device, proc) }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    /// Headsets can be an input too. Leaves their microphone off by only asking for the tap's stream.
    private func ignoreInputs() {
        let count = device.values(Property(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)).count
        guard count > 1, let proc else { return }
        let flags = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let size = flags + count * MemoryLayout<UInt32>.size
        let memory = UnsafeMutableRawPointer.allocate(byteCount: max(size, MemoryLayout<AudioHardwareIOProcStreamUsage>.size), alignment: 8)
        defer { memory.deallocate() }
        let usage = memory.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        usage.pointee.mIOProc = unsafeBitCast(proc, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(count)
        let isOn = (memory + flags).assumingMemoryBound(to: UInt32.self)
        for index in 0..<count { isOn[index] = index == count - 1 ? 1 : 0 }
        var address = Property(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput).address
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(size), memory)
    }
}

/// Keeps one tap per app that isn't at full volume. Core Audio calls can take a while, so they run on
/// their own queue.
final class Engine {
    private let queue = DispatchQueue(label: "com.kalenwallin.mysound.engine", qos: .userInitiated)
    private var taps: [String: AppTap] = [:]
    private var plans: [String: Plan] = [:]
    private var output: String?
    private let failed: @MainActor (String?) -> Void

    /// Playing keeps the Mac awake, so it stops a while after the app does.
    private let idleTime: TimeInterval = 5

    init(failed: @escaping @MainActor (String?) -> Void) { self.failed = failed }

    func apply(_ plans: [String: Plan], output: String?) {
        queue.async {
            if output != self.output { self.taps.removeAll() }
            self.output = output
            self.plans = plans
            self.update()
        }
    }

    /// Hands every app back to macOS before quitting.
    func stop() { queue.sync { taps.removeAll() } }

    private func update() {
        var problem: String?
        for id in Array(taps.keys) where plans[id].map({ $0.processes.isEmpty }) ?? true { taps[id] = nil }
        for (id, plan) in plans where !plan.processes.isEmpty {
            // At full volume a new tap isn't needed. An existing one stays until the app is quiet, since
            // removing it can be heard.
            if plan.gain == 1, taps[id] == nil || !plan.playing {
                taps[id] = nil
                continue
            }
            guard let output else { continue }
            do {
                if taps[id]?.processes != plan.processes {
                    let gain = taps[id]?.gain ?? plan.gain
                    taps[id] = nil
                    taps[id] = try AppTap(processes: plan.processes, gain: gain, output: output)
                }
                guard let tap = taps[id] else { continue }
                tap.gain = plan.gain
                if plan.playing {
                    try tap.start()
                } else {
                    tap.stop(after: idleTime, on: queue)
                }
            } catch {
                // Full volume is better than silence.
                taps[id] = nil
                problem = error.localizedDescription
            }
        }
        DispatchQueue.main.async { [failed] in failed(problem) }
    }
}
