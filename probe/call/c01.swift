struct CallState: Equatable {
    enum Turn: Equatable { case idle, hearing, thinking, speaking }
    enum Link: Equatable { case connecting, online, reconnecting(attempt: Int), lost }
    struct Approval: Equatable, Identifiable { let id: String; let question: String; let detail: String; let expires: Date }

    var turn: Turn = .idle
    var link: Link = .connecting
    var approvals: [Approval] = []      // queue; first one is shown
    var muted = false
    var interrupted = false             // phone call, alarm
    var ended = false
}
