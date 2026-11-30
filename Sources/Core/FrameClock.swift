import AppKit

/// One coalesced clock. All app views share the same internal cadence.
final class FrameClock {
    static let shared = FrameClock()
    private final class Entry {
        weak var view: OrbitMetalView?
        init(view: OrbitMetalView) { self.view = view }
    }
    private var entries: [Entry] = []
    private var timer: DispatchSourceTimer?
    private var rate = 0
    var hasActiveAnimation: Bool { timer != nil }

    func update(_ view: OrbitMetalView) {
        entries.removeAll { $0.view == nil || $0.view === view }
        if !view.animationPaused { entries.append(Entry(view: view)) }
        schedule()
    }

    private func schedule() {
        let desired = entries.compactMap(\.view).map(\.preferredFramesPerSecond).max() ?? 0
        guard desired != rate else { return }
        timer?.setEventHandler {}; timer?.cancel(); timer = nil; rate = desired
        guard desired > 0 else { return }
        let interval = 1.0/Double(desired)
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.schedule(deadline: .now()+interval,repeating: interval,leeway: .milliseconds(5))
        clock.setEventHandler { [weak self] in self?.tick() }
        timer = clock; clock.resume()
    }

    private func tick() {
        for entry in entries {
            guard let view = entry.view, !view.animationPaused else { continue }
            view.renderSingleFrame()
        }
        if entries.contains(where: { $0.view == nil || $0.view!.animationPaused }) {
            entries.removeAll { $0.view == nil || $0.view!.animationPaused }
            schedule()
        }
    }
}
