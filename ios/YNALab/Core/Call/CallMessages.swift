import Foundation

/// What the PC says during a call (docs/api.md, "Calls with Claude").
enum FromPC: Equatable, Sendable {
    /// Something Claude may do only if the user agrees.
    struct Question: Equatable, Sendable {
        let id: String
        /// The id of the sentence that says it aloud.
        let sentence: String
        let question: String
        let details: String?
        let isHighRisk: Bool
        let expiresAt: Date
    }

    enum Outcome: String, Sendable { case done, interrupted, error }

    case ready(resumed: Bool, running: Bool, approvals: [Question])
    case heard(String)
    case activity(kind: String, text: String)
    case sentence(id: String, text: String)
    /// The samples come right after, in a binary message.
    case audio(id: String, rate: Double)
    /// The PC could not say this one: the phone does.
    case noAudio(String)
    case question(Question)
    case resolved(id: String, outcome: CallScene.Approval.Outcome)
    case request(id: String, op: String, args: JSONValue, expiresAt: Date?)
    case showChat(String, image: String?)
    case turnEnd(Outcome, error: String?, text: String?)
    case ended(String?)

    struct Numbered: Sendable {
        let seq: Int
        let message: FromPC
    }

    /// nil for a message this version does not know.
    static func parse(_ data: Data) throws -> Numbered? {
        let e = try BridgeJSON.decoder.decode(Envelope.self, from: data)
        guard let message = e.message else { return nil }
        return Numbered(seq: e.seq ?? 0, message: message)
    }

    private struct Ask: Decodable {
        let id: String?
        let sentence: String?
        let question: String?
        let details: String?
        let risk: String?
        let expiresAt: String?

        var value: Question? {
            guard let id, let question else { return nil }
            return Question(id: id, sentence: sentence ?? "question-\(id)", question: question, details: details, isHighRisk: risk == "high",
                            expiresAt: FromPC.date(expiresAt) ?? Date().addingTimeInterval(60))
        }
    }

    private struct Envelope: Decodable {
        let type: String
        let seq: Int?
        let id: String?
        let text: String?
        let kind: String?
        let rate: Double?
        let outcome: String?
        let error: String?
        let op: String?
        let args: JSONValue?
        let expiresAt: String?
        let chatId: String?
        let image: String?
        let resumed: Bool?
        let running: Bool?
        let approvals: [Ask]?
        let ask: Ask

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            type = try c.decode(String.self, forKey: .type)
            seq = try? c.decode(Int.self, forKey: .seq)
            id = try? c.decode(String.self, forKey: .id)
            text = try? c.decode(String.self, forKey: .text)
            kind = try? c.decode(String.self, forKey: .kind)
            rate = try? c.decode(Double.self, forKey: .rate)
            outcome = try? c.decode(String.self, forKey: .outcome)
            error = try? c.decode(String.self, forKey: .error)
            op = try? c.decode(String.self, forKey: .op)
            args = try? c.decode(JSONValue.self, forKey: .args)
            expiresAt = try? c.decode(String.self, forKey: .expiresAt)
            chatId = try? c.decode(String.self, forKey: .chatId)
            image = try? c.decode(String.self, forKey: .image)
            resumed = try? c.decode(Bool.self, forKey: .resumed)
            running = try? c.decode(Bool.self, forKey: .running)
            approvals = try? c.decode([Ask].self, forKey: .approvals)
            // The fields of a question lie at the same level as the others.
            ask = try Ask(from: decoder)
        }

        private enum Key: String, CodingKey {
            case type, seq, id, text, kind, rate, outcome, error, op, args, expiresAt, chatId, image, resumed, running, approvals
        }

        var message: FromPC? {
            switch type {
            case "ready": .ready(resumed: resumed ?? false, running: running ?? false, approvals: (approvals ?? []).compactMap(\.value))
            case "heard": id.map(FromPC.heard)
            case "activity": .activity(kind: kind ?? "other", text: text ?? "")
            case "sentence": id.map { FromPC.sentence(id: $0, text: text ?? "") }
            case "audio": id.map { FromPC.audio(id: $0, rate: rate ?? 24_000) }
            case "no_audio": id.map(FromPC.noAudio)
            case "permission_request": ask.value.map(FromPC.question)
            case "permission_resolved": id.map { FromPC.resolved(id: $0, outcome: FromPC.outcome(outcome)) }
            case "phone_request": id.flatMap { id in op.map { FromPC.request(id: id, op: $0, args: args ?? [:], expiresAt: FromPC.date(expiresAt)) } }
            case "show_chat": chatId.map { FromPC.showChat($0, image: image) }
            case "turn_end": .turnEnd(Outcome(rawValue: outcome ?? "") ?? .done, error: error, text: text)
            case "ended": .ended(text)
            default: nil
            }
        }
    }

    private static func outcome(_ text: String?) -> CallScene.Approval.Outcome {
        switch text {
        case "allowed": .allowed
        case "denied": .denied
        case "expired": .expired
        default: .cancelled
        }
    }

    /// With or without fractions of a second.
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}

/// What the phone says to the PC.
enum ToPC: Equatable, Sendable {
    case say(id: String, text: String, context: JSONValue)
    case interrupt
    case permission(id: String, allow: Bool)
    case result(id: String, PhoneResult)
    case bye

    enum PhoneResult: Equatable, Sendable {
        case done(JSONValue)
        case failed(PhoneActionError)
    }

    struct Hello: Equatable, Sendable {
        let callId: String
        let mode: CallKind
        let lastSeq: Int
        let voice: String?
        let context: JSONValue
    }

    static func hello(_ h: Hello) -> JSONValue {
        ["type": "hello", "v": 2, "callId": .string(h.callId), "mode": .string(h.mode.rawValue), "lastSeq": .number(Double(h.lastSeq)), "model": "smart",
         "voice": h.voice.map(JSONValue.string) ?? .null, "context": h.context]
    }

    var json: JSONValue {
        switch self {
        case .say(let id, let text, let context): ["type": "say", "id": .string(id), "text": .string(text), "context": context]
        case .interrupt: ["type": "interrupt"]
        case .permission(let id, let allow): ["type": "permission_response", "id": .string(id), "allow": .bool(allow)]
        case .result(let id, .done(let value)): ["type": "phone_result", "id": .string(id), "ok": true, "result": value]
        case .result(let id, .failed(let error)): ["type": "phone_result", "id": .string(id), "ok": false, "error": .string(error.rawValue)]
        case .bye: ["type": "bye"]
        }
    }
}

/// What Claude has to know at this moment of the call: only the changes travel.
struct CallContext: Equatable, Sendable {
    var sight = CallScene.Sight.none
    /// The chat of the PC open on the phone: "tell it yes" has a clear target.
    var chat: String?
    var agenda: [JSONValue] = []

    func changes(since old: CallContext?, now: Date) -> JSONValue {
        var fields: [String: JSONValue] = ["now": .string(now.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current)))]
        if old?.sight != sight {
            switch sight {
            case .none: fields["view"] = "none"
            case .pc(let screen):
                fields["view"] = "pc"
                fields["screen"] = .number(Double(screen))
            case .phone: fields["view"] = "phone"
            case .camera: fields["view"] = "camera"
            }
        }
        if old == nil || old?.chat != chat { fields["chat"] = chat.map(JSONValue.string) ?? .null }
        if old?.agenda != agenda { fields["agenda"] = .array(agenda) }
        return .object(fields)
    }
}
