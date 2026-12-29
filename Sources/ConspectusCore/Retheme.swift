import Foundation

// Theme reload of the yazi panes (after a light↔dark switch, or ⌘R). yazi
// picks its Catppuccin flavor only at startup, so the app relaunches each
// pane — but only once the pane is idle. The bundled plugin refuses while the
// pane is in use and names the reason; the app keeps asking and the shortcut
// bar says what it is waiting for. This file holds the state of that wait
// (`YaziRetheme`); the shell (Panel+Terminal) sends what it decides and runs
// the retry timer.

/// Reason words the plugin sends in `@RESTART_REFUSED:<peer>:<reason>`.
/// `tasks`/`selection` are transient (the app retries); `error` is final
/// for that pane (the plugin could not read yazi's state).
public let rethemeRefusalTasks = "tasks"
public let rethemeRefusalSelection = "selection"
public let rethemeRefusalError = "error"

/// Shortcut-bar line while yazi panes are owed a theme restart. `refusals`
/// maps a pending pane ("L"/"R") to the reason word of its last refusal; a
/// pane without an entry has not answered yet. An unknown reason word is
/// shown verbatim rather than dropped, so a plugin drift stays visible.
public func rethemeWaitSummary(pending: Set<String>, refusals: [String: String]) -> String {
    let reasons = Set(pending.compactMap { refusals[$0] })
    var waits: [String] = []
    if reasons.contains(rethemeRefusalTasks) { waits.append("file tasks") }
    if reasons.contains(rethemeRefusalSelection) { waits.append("the selection to clear") }
    waits += reasons.subtracting([rethemeRefusalTasks, rethemeRefusalSelection]).sorted()
    if waits.isEmpty { return "re-theming yazi…" }
    return "yazi re-theme waits for " + waits.joined(separator: " and ")
}

/// Where a theme reload of the yazi panes stands, and its rules: which panes
/// ("L"/"R") are still owed a restart, why they refused, when the app stops
/// asking, and whether a pane quitting now is the requested restart. Each
/// step returns what the shell must do; the value itself never sends, waits
/// or draws.
public struct YaziRetheme: Equatable, Sendable {
    /// How often a busy pane is asked again.
    public static let retryInterval: TimeInterval = 5
    /// How long the app keeps asking before it leaves ⌘R to the user. The
    /// automatic switch (sunrise/sunset) usually meets an idle pane; a
    /// selection or a long copy is what the retries wait out.
    public static let timeout: TimeInterval = 15 * 60
    /// How long after an ask a pane quitting counts as the restart: an idle
    /// pane quits well within it, and a refused ask simply expires, so a
    /// later manual `q` quits normally.
    public static let restartWindow: TimeInterval = 4

    /// Panes still owed a restart.
    public private(set) var pending: Set<String> = []
    /// Reason word of each pending pane's last refusal.
    public private(set) var refusals: [String: String] = [:]
    /// Standing note once the app stopped asking (deadline passed, or the
    /// plugin could not read yazi's state); cleared by the next request or
    /// the last relaunch.
    public private(set) var note: String?
    private var deadline = Date.distantPast
    private var restartArmedUntil = Date.distantPast

    public init() {}

    /// What one attempt asks of the shell.
    public enum Attempt: Equatable, Sendable {
        /// Nothing left to ask; stop the retries.
        case done
        /// The deadline passed; these panes stayed busy. `note` is set.
        case gaveUp(stillBusy: [String])
        /// Ask `target` ("L", "R" or "*" for both) and retry after
        /// `retryInterval`.
        case ask(target: String)
    }

    /// What a `@RESTART_REFUSED` answer meant.
    public enum Refusal: Equatable, Sendable {
        /// Malformed, or from a pane that is not pending — nothing changed.
        case unexpected
        /// The plugin cannot read yazi's state: that pane is dropped and
        /// `note` says so.
        case final(peer: String)
        /// A transient reason, remembered for the bar; the retry goes on.
        case waiting(peer: String, reason: String)
    }

    /// Start a reload for `peers`, asking until `now + timeout`; forgets any
    /// earlier refusals and note.
    public mutating func request(peers: Set<String>, now: Date) {
        pending = peers
        deadline = now.addingTimeInterval(Self.timeout)
        refusals = [:]
        note = nil
    }

    /// One attempt at `now`. `secondPaneOpen` false drops "R" (the split was
    /// closed meanwhile). An `.ask` also opens the restart window.
    public mutating func attempt(now: Date, secondPaneOpen: Bool) -> Attempt {
        if !secondPaneOpen { pending.remove("R") }
        guard !pending.isEmpty else { return .done }
        if now >= deadline {
            let busy = pending.sorted()
            note = "theme changed — ⌘R re-themes yazi when you are ready"
            pending = []
            return .gaveUp(stillBusy: busy)
        }
        restartArmedUntil = now.addingTimeInterval(Self.restartWindow)
        return .ask(target: pending.count == 2 ? "*" : pending.first!)
    }

    /// Take a `@RESTART_REFUSED:<peer>:<reason>` body.
    public mutating func refused(_ body: String) -> Refusal {
        let parts = body.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, pending.contains(parts[0]) else { return .unexpected }
        let (peer, reason) = (parts[0], parts[1])
        if reason == rethemeRefusalError {
            pending.remove(peer)
            note = "theme reload failed — plugin could not read yazi's state; ⌘R to retry"
            return .final(peer: peer)
        }
        refusals[peer] = reason
        return .waiting(peer: peer, reason: reason)
    }

    /// A pane came back re-themed. Returns true when it was the last one:
    /// the retries end and the note goes.
    public mutating func relaunched(_ peer: String) -> Bool {
        pending.remove(peer)
        refusals[peer] = nil
        guard pending.isEmpty else { return false }
        note = nil
        return true
    }

    /// Whether a yazi pane quitting at `now` is the requested restart.
    public func isRestartArmed(now: Date) -> Bool { now < restartArmedUntil }

    /// The shortcut-bar line: the standing note, else what the reload waits
    /// for; nil when no reload is under way.
    public var barText: String? {
        if let note = note { return note }
        return pending.isEmpty ? nil : rethemeWaitSummary(pending: pending, refusals: refusals)
    }
}
