// Checks the parts that don't need a sound device. Run with test/run.sh.
import Foundation

@main
struct Tests {
    static var failures = 0

    static func expect(_ condition: Bool, _ name: String) {
        print(condition ? "ok    \(name)" : "FAIL  \(name)")
        if !condition { failures += 1 }
    }

    static func main() {
        levels()
        mixing()
        listing()
        bundles()
        if failures > 0 { exit(1) }
    }

    static func levels() {
        expect(gain(volume: 1, muted: false) == 1, "full volume leaves the sound alone")
        expect(gain(volume: 0.5, muted: false) == 0.25, "half way is a quarter of the signal")
        expect(gain(volume: 1, muted: true) == 0, "mute is silent at any volume")
    }

    static func mixing() {
        let input = [Float](repeating: 1, count: 2 * 2048)

        var output = [Float](repeating: 0, count: input.count)
        var level: Float = 0.25
        mix(input, channels: 2, into: &output, channels: 2, frames: 2048, gain: &level, target: 0.25)
        expect(output.allSatisfy { $0 == 0.25 }, "a steady volume scales every sample")

        output = .init(repeating: 0, count: input.count)
        level = 1
        mix(input, channels: 2, into: &output, channels: 2, frames: 2048, gain: &level, target: 0)
        let largest = zip(output, output.dropFirst(2)).map { abs($0 - $1) }.max()!
        expect(largest < 0.002, "a change fades instead of clicking")
        expect(output.last == 0 && level == 0, "a fade ends at the new volume")

        var mono = [Float](repeating: 0, count: 4)
        level = 1
        mix([1, 0, 1, 0, 1, 0, 1, 0], channels: 2, into: &mono, channels: 1, frames: 4, gain: &level, target: 1)
        expect(mono == [0.5, 0.5, 0.5, 0.5], "a mono device gets both sides")

        var surround = [Float](repeating: 0, count: 8)
        mix([1, 0.5, 1, 0.5], channels: 2, into: &surround, channels: 4, frames: 2, gain: &level, target: 1)
        expect(surround == [1, 0.5, 0, 0, 1, 0.5, 0, 0], "a surround device plays through its front speakers")
    }

    static func listing() {
        func app(_ name: String, pinned: Bool = false) -> AppSettings { AppSettings(name: name, path: "", pinned: pinned) }
        let apps = ["a": app("zoom"), "b": app("Arc"), "c": app("Spotify", pinned: true), "d": app("Discord", pinned: true), "e": app("Quiet")]
        let items = listed(apps, recent: ["a", "b"], playing: ["a"])
        expect(items.map(\.id) == ["d", "c", "b", "a"], "pinned apps come first, then by name")
        expect(items.filter(\.playing).map(\.id) == ["a"], "only playing apps are marked as playing")

        let changed = AppSettings(name: "Arc", path: "/Applications/Arc.app", volume: 0.3, muted: true, pinned: true)
        let copy = try? JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(changed))
        expect(copy == changed, "settings survive a restart")
    }

    static func bundles() {
        let helper = "/Applications/Discord.app/Contents/Frameworks/Discord Helper.app/Contents/MacOS/Discord Helper"
        expect(outermostApp(helper) == "/Applications/Discord.app", "a helper belongs to the app around it")
        expect(outermostApp("/usr/bin/afplay") == nil, "a command line tool has no app")
    }
}
