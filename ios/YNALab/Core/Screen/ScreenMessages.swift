import CoreGraphics
import Foundation

enum MouseButton: String, Sendable { case left, right }

/// What the phone tells the PC on /ws/video (docs/api.md, "PC screen").
enum ScreenInput: Encodable, Equatable, Sendable {
    /// 0…1 on the monitor.
    case move(x: Double, y: Double)
    case button(MouseButton, down: Bool)
    /// 1/120 of a notch, positive up and right.
    case wheel(dx: Int, dy: Int)
    /// `erase` characters go away before the text is written.
    case text(String, erase: Int)
    case key(String)
    case ack(UInt32)
    case refresh
    case ping(Double)

    /// About the pictures, not something the user did.
    var isHousekeeping: Bool {
        switch self {
        case .ack, .refresh, .ping: true
        default: false
        }
    }

    private enum Name: String, CodingKey { case type, x, y, button, down, dx, dy, text, erase, key, count, seq, t }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Name.self)
        switch self {
        case .move(let x, let y):
            try c.encode("move", forKey: .type)
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
        case .button(let button, let down):
            try c.encode("button", forKey: .type)
            try c.encode(button.rawValue, forKey: .button)
            try c.encode(down, forKey: .down)
        case .wheel(let dx, let dy):
            try c.encode("wheel", forKey: .type)
            try c.encode(dx, forKey: .dx)
            try c.encode(dy, forKey: .dy)
        case .text(let text, let erase):
            try c.encode("text", forKey: .type)
            try c.encode(text, forKey: .text)
            try c.encode(erase, forKey: .erase)
        case .key(let key):
            try c.encode("key", forKey: .type)
            try c.encode(key, forKey: .key)
            try c.encode(1, forKey: .count)
        case .ack(let number):
            try c.encode("ack", forKey: .type)
            try c.encode(number, forKey: .seq)
        case .refresh:
            try c.encode("refresh", forKey: .type)
        case .ping(let time):
            try c.encode("ping", forKey: .type)
            try c.encode(time, forKey: .t)
        }
    }
}

/// What waits to be sent, in order. On a slow network the positions of the pointer do not queue up: only the newest
/// one matters, and turns of the wheel add up.
struct Outbox {
    private(set) var waiting: [ScreenInput] = []

    mutating func add(_ input: ScreenInput) {
        // One is enough: when the network stands still they would pile up.
        if case .ping = input, waiting.contains(where: { if case .ping = $0 { true } else { false } }) { return }
        if let last = waiting.lastIndex(where: { !$0.isHousekeeping }) {
            switch (waiting[last], input) {
            case (.move, .move):
                waiting[last] = input
                return
            case (.wheel(let dx, let dy), .wheel(let moreX, let moreY)):
                waiting[last] = .wheel(dx: dx + moreX, dy: dy + moreY)
                return
            default: break
            }
        }
        waiting.append(input)
    }

    mutating func next() -> ScreenInput? { waiting.isEmpty ? nil : waiting.removeFirst() }
}

/// What the PC tells the phone, besides the pictures.
struct ScreenNews: Decodable {
    let type: String
    // The monitor ("video") and the pointer on it ("cursor").
    let x: Double?
    let y: Double?
    let width: Double?
    let height: Double?
    let codec: String?
    let visible: Bool?
    let state: String?
    // The shape of the pointer: complete the first time, later only its id.
    let id: Int?
    let w: Int?
    let h: Int?
    let hotX: Int?
    let hotY: Int?
    let rgba: Data?
    // The answer to a ping.
    let t: Double?
    let kbps: Double?
    let message: String?
}

/// The shape of the PC's pointer, with the pixel that points.
struct PointerShape: Equatable {
    let width: Int
    let height: Int
    let hotX: Int
    let hotY: Int
    let rgba: Data

    init?(_ news: ScreenNews) {
        guard let w = news.w, let h = news.h, let rgba = news.rgba, (1...512).contains(w), (1...512).contains(h), rgba.count == w * h * 4 else { return nil }
        width = w
        height = h
        hotX = news.hotX ?? 0
        hotY = news.hotY ?? 0
        self.rgba = rgba
    }

    enum Look: Equatable { case arrow, bar, other }

    /// The two most common pointers are drawn by the app, sharp at every size.
    var look: Look {
        if hotX * 16 <= width, hotY * 16 <= height { return .arrow }
        guard let box = visibleBox else { return .other }
        let isTall = box.height >= box.width * 2 && box.width * 3 <= CGFloat(width)
        let isInside = box.contains(CGPoint(x: hotX, y: hotY)) && CGFloat(hotY) > box.minY + box.height * 0.2
        return isTall && isInside ? .bar : .other
    }

    private var visibleBox: CGRect? {
        var left = width, right = -1, top = height, bottom = -1
        for (i, value) in rgba.enumerated() where i % 4 == 3 && value > 40 {
            let x = i / 4 % width, y = i / 4 / width
            left = min(left, x)
            right = max(right, x)
            top = min(top, y)
            bottom = max(bottom, y)
        }
        return right < 0 ? nil : CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}
