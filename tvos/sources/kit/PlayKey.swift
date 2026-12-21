import Foundation

/// The remote's Play/Pause. tvOS hands a press to the focused view, or,
/// while the app holds the system's transport, to MPRemoteCommandCenter
/// instead; both ways lead here, so the focused control that plays takes the
/// press whichever way it came, and one press acts once.
@MainActor
public final class PlayKey {
    public static let shared = PlayKey()

    /// Presses closer together than this are one press arriving both ways.
    static let echo: Duration = .milliseconds(250)

    private var focused: (id: UUID, action: () -> Void)?
    private var covers: Set<UUID> = []
    private var last: ContinuousClock.Instant?
    private let now: () -> ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) { self.now = now }

    /// `action` while the control `id` has focus; nil once it loses it, which
    /// leaves alone a control that has taken the focus since.
    public func focus(_ id: UUID, _ action: (() -> Void)?) {
        if let action {
            focused = (id, action)
        } else if focused?.id == id {
            focused = nil
        }
    }

    /// A player `id` shows over the controls while `on`; its own transport
    /// keeps Play/Pause, whatever focus the screen behind it holds.
    public func cover(_ id: UUID, _ on: Bool) {
        if on { covers.insert(id) } else { covers.remove(id) }
    }

    public func press(_ action: () -> Void) {
        let at = now()
        if let last, at - last < Self.echo { return }
        last = at
        action()
    }

    /// Play, pause or toggle for the focused control that plays; false
    /// leaves the command to whoever holds the transport.
    public func take(_ command: RemoteCommand) -> Bool {
        guard covers.isEmpty, let focused, [.play, .pause, .toggle].contains(command) else { return false }
        press(focused.action)
        return true
    }
}
