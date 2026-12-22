import Foundation
import Observation

/// The call with Claude. It lives above the whole app: the user can shrink it and look at something else.
@MainActor
@Observable
final class CallCenter {
    /// nil when there is no call.
    private(set) var kind: CallKind?
    /// Fills the screen; otherwise it is a bar above the tabs.
    var isExpanded = false

    var isActive: Bool { kind != nil }

    @ObservationIgnored weak var app: AppModel?

    /// `chat`: the call is about this chat of the PC, Claude reads it first.
    func start(_ kind: CallKind, chat: String? = nil) {
        guard self.kind == nil else { isExpanded = true; return }
        self.kind = kind
        isExpanded = true
    }

    func hangUp() {
        kind = nil
        isExpanded = false
    }
}
