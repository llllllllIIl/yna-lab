import Foundation

/// Why the phone could not do what Claude asked (docs/api.md, "phone_result").
enum PhoneActionError: String, Error {
    /// The permission is off in the iPhone's settings.
    case notAuthorized = "not_authorized"
    case notFound = "not_found"
    case invalid
    case failed
}

extension AppModel {
    /// What Claude can do on the phone during a call (docs/api.md, "phone_request").
    func perform(_ op: String, _ args: JSONValue) async throws -> JSONValue {
        switch op {
        case _ where op.hasPrefix("agenda_"): return try agenda.perform(op, args)
        case _ where op.hasPrefix("alarm"): return try await alarms.perform(op, args)
        case "app_open":
            guard let tab = args["section"]?.string.flatMap(AppTab.init(rawValue:)) else { throw PhoneActionError.invalid }
            router.open(.tab(tab))
            call.isExpanded = false
            return [:]
        default: throw PhoneActionError.invalid
        }
    }
}
