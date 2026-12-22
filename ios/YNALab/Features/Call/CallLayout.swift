import CoreGraphics

/// How the parts of a call share the height of the screen. The keys never move; when space is short the face shrinks
/// first, then the user's own words go away, then the picture of the PC is cut, and at the end the card covers the captions.
struct CallLayout: Equatable {
    struct Room: Equatable {
        var width: CGFloat
        /// Where the header ends and where the keys, or the field, begin.
        var top: CGFloat
        var bottom: CGFloat
        /// Height of the card above the keys; 0 without a card.
        var card: CGFloat = 0
        var cardGap: CGFloat = 12
        var hasPicture = true
        var isTyping = false
        /// Two lines of Claude's words, and one of the user's.
        var speech: CGFloat = 54
        var heard: CGFloat = 20
        /// The radius the face would like.
        var radius: CGFloat = 74
    }

    /// Height of the PC's picture; 0 without it.
    var picture: CGFloat = 0
    /// nil: there is no room for the face.
    var radius: CGFloat?
    /// From the bottom of the picture (or of the header) to the ring.
    var ringTop: CGFloat = 0
    var showsHeard = true
    var showsSpeech = true

    static let ringRatio: CGFloat = 3.04
    static let captionTop: CGFloat = 5
    private static let ringMargin: CGFloat = 8
    /// Between the captions, or the picture, and what is below: the card, the field or the keys.
    static let bottomMargin: CGFloat = 9
    private static let shortestPicture: CGFloat = 180

    init(_ room: Room) {
        let whole = room.hasPicture ? (room.width * 9 / 16).rounded() : 0
        let shortest = room.hasPicture ? min(whole, room.isTyping ? 150 : Self.shortestPicture) : 0
        let smallest = min(room.radius, 42)
        let free = max(0, room.bottom - room.top - Self.bottomMargin - (room.card > 0 ? room.card + room.cardGap : 0))

        func ring(_ radius: CGFloat) -> CGFloat { radius * Self.ringRatio + Self.ringMargin }
        func captions(heard: Bool) -> CGFloat { Self.captionTop + room.speech + (heard ? room.heard + 4 : 0) }

        picture = whole
        if free >= whole + ring(smallest) + captions(heard: true) {
            radius = smallest
        } else if free >= whole + ring(smallest) + captions(heard: false) {
            radius = smallest
            showsHeard = false
        } else if free >= shortest + ring(smallest) + captions(heard: false) {
            radius = smallest
            showsHeard = false
            picture = free - ring(smallest) - captions(heard: false)
        } else if room.isTyping, free >= shortest + captions(heard: false) {
            // Whoever writes wants to read the answer more than to see the face.
            radius = nil
            showsHeard = false
            picture = min(whole, free - captions(heard: false))
        } else {
            showsHeard = false
            showsSpeech = false
            radius = free >= shortest + ring(smallest) ? smallest : nil
            picture = radius == nil ? min(whole, max(shortest, free)) : min(whole, free - ring(smallest))
        }
        let text = showsSpeech ? captions(heard: showsHeard) : 0
        if radius != nil {
            // The face takes what is left, up to the size it likes.
            let largest = (free - picture - text - Self.ringMargin) / Self.ringRatio
            radius = min(room.radius, max(smallest, largest))
        }
        let used = picture + text + (radius.map(ring) ?? 0)
        ringTop = Self.ringMargin + max(0, free - used) * 0.44
    }
}
