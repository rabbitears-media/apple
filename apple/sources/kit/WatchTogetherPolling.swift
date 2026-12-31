import Foundation

/// How this device hears the shared state: lists the title while in none,
/// then polls the one it is in, and checks the player against it.
extension WatchTogetherModel {
    /// Lists the title until this profile is in one, then samples the clock
    /// and holds a poll for each change. A failed poll waits longer each
    /// time; a refused one stops polling.
    func keepPolling() async {
        let stepped = sampleAgainAfterClockSteps()
        defer { NotificationCenter.default.removeObserver(stepped) }
        refused = false
        var backoff = Backoff()
        while !Task.isCancelled && !refused {
            if current == nil {
                await listUntilIn()
                continue
            }
            let sampling = sampled < Self.samples
            if sampling { sampled += 1 }
            let version = current?.version
            let began = now()
            guard await poll(held: !sampling) else {
                try? await Task.sleep(for: min(backoff.failed(), Self.retryAtMost))
                continue
            }
            backoff.succeeded()
            // A hold that ran out is asked again at once: a change in the gap would be heard late. An answer
            // that came back unchanged and quick waits.
            if !sampling && current?.version == version && now().timeIntervalSince(began) < Self.heldAtLeast {
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Lists the title at once, then again on each Watch Together event or
    /// resync, and after a failed list as a failed poll is, until this device
    /// is in one or the server refuses it.
    private func listUntilIn() async {
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self)
        var heard: Task<Void, Never>?
        if let live {
            let events = live.events()
            live.start(client)
            heard = Task {
                for await batch in events where batch.isEmpty || batch.contains(where: { $0.kind == .watchTogether }) {
                    wake.yield()
                }
            }
        }
        joined = wake
        var backoff = Backoff()
        var retry: Task<Void, Never>?
        func list() async {
            retry?.cancel()
            if await refresh() { return backoff.succeeded() }
            if refused { return wake.finish() }
            let wait = min(backoff.failed(), Self.retryAtMost)
            retry = Task {
                try? await Task.sleep(for: wait)
                if !Task.isCancelled { wake.yield() }
            }
        }
        defer {
            retry?.cancel()
            joined = nil
            if let heard {
                heard.cancel()
                live?.stop()
            }
        }
        await list()
        for await _ in wakes {
            if current != nil || refused { return }
            await list()
        }
    }

    /// Signed out or locked, the server answers no list or poll.
    func noteRefusal(_ api: APIError?) {
        if let api, api.status == 401 || api.code == .deviceLocked { refused = true }
    }

    private func correcting() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if let output { correct(output) }
        }
    }

    /// While a screen shows it, the drift check runs only while a player
    /// plays or holds the shared state, and the hold check only during a
    /// hold or while its waiting list shows.
    func keepTicking() {
        let shown = polling != nil
        if shown && output != nil && (current?.playing == true || held) {
            if corrections == nil { corrections = Task { await correcting() } }
        } else {
            corrections?.cancel()
            corrections = nil
        }
        if shown && (held || waiting != nil) {
            if holds == nil { holds = Task { await holding() } }
        } else {
            holds?.cancel()
            holds = nil
        }
    }
}
