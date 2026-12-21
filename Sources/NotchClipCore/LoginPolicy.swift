/// Whether NotchClip opens by itself when you log in. It does unless you turn it off,
/// and a choice made in the app or in System Settings is kept.
public enum LoginPolicy {
    /// What macOS reports about the login item.
    public enum State: Sendable { case enabled, requiresApproval, notRegistered, notFound }
    public enum Step: Equatable, Sendable { case register, unregister, askForApproval, nothing }

    /// `choice` is nil until the user turns the option on or off in NotchClip.
    public static func wanted(choice: Bool?) -> Bool { choice ?? true }

    /// What to do at launch. A missing registration (first run, or an update that replaced the app)
    /// is made again; a login item switched off in System Settings is asked about only once.
    public static func step(choice: Bool?, state: State, approvalAsked: Bool) -> Step {
        if wanted(choice: choice) {
            switch state {
            case .enabled: return .nothing
            case .notRegistered, .notFound: return .register
            case .requiresApproval: return approvalAsked ? .nothing : .askForApproval
            }
        }
        switch state {
        case .enabled, .requiresApproval: return .unregister
        case .notRegistered, .notFound: return .nothing
        }
    }
}
