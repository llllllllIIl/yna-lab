import CoreGraphics

/// Where everything is on the remote screen. The picture is always the same view, so it lives through a rotation.
struct ScreenLayout: Equatable {
    /// The whole display, the parts of it covered by the system, and the height of the keyboard when it is open.
    var size: CGSize
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var side: CGFloat = 0
    var keyboard: CGFloat = 0
    /// Landscape: only the picture.
    var isFull = false
    /// Landscape: the island is at the right, so the keys go to the left.
    var isMirrored = false
    /// Width over height of the monitor.
    var proportions: CGFloat = 16 / 9

    var isLandscape: Bool { size.width > size.height }

    /// Keys beside the picture in landscape.
    enum Key: CaseIterable { case hide, close, trackpad, touch, drag, right, scroll, screen, rotate }

    private static let column: CGFloat = 161
    private static let keyWidth: CGFloat = 76
    static let rowHeight: CGFloat = 44

    /// Room kept free at the sides in landscape: the island, or a finger's margin where there is none.
    private var edge: CGFloat { side > 0 ? side : 10 }
    /// Room under the last row: the home area, or a margin.
    private var foot: CGFloat { isLandscape ? max(bottom, 8) + 1 : max(bottom, 14) }

    // MARK: Row of the field and of the PC's keys

    /// In landscape the field and the keys share it; upright it holds the field, Backspace and Invio.
    var row: CGRect {
        let y = keyboard > 0 ? size.height - keyboard - Self.rowHeight - 8 : size.height - foot - Self.rowHeight
        let margin = isLandscape ? edge : 20
        return CGRect(x: margin, y: y, width: size.width - margin * 2, height: Self.rowHeight)
    }

    /// Upright: the row that scrolls, over the field.
    var keys: CGRect { CGRect(x: 0, y: row.minY - 56, width: size.width, height: Self.rowHeight) }

    // MARK: Upright

    var header: CGRect { CGRect(x: 20, y: top > 30 ? top - 1 : top + 6, width: size.width - 40, height: 44) }

    var modes: CGRect? {
        guard !isLandscape, keyboard == 0 else { return nil }
        return CGRect(x: 20, y: keys.minY - 70, width: size.width - 40, height: 58)
    }

    /// The pad and the lane "Scorri" beside it; nil when the keyboard leaves no room.
    var pad: CGRect? {
        guard !isLandscape else { return nil }
        let y = picture.maxY + 14, end = (modes?.minY ?? keys.minY) - 14
        guard end - y >= 44 else { return nil }
        return CGRect(x: 20, y: y, width: size.width - 40, height: end - y)
    }

    // MARK: Picture

    var picture: CGRect {
        guard isLandscape else {
            let y = header.maxY + 8
            let whole = (size.width / proportions).rounded()
            // A monitor turned upright leaves room for the pad; on small phones the keyboard cuts the picture.
            let end = modes.map { $0.minY - 14 - 134 } ?? keys.minY - 12
            return CGRect(x: 0, y: y, width: size.width, height: max(60, min(whole, end - y)))
        }
        if isFull, keyboard == 0 {
            let width = min(size.width, size.height * proportions)
            return CGRect(x: ((size.width - width) / 2).rounded(), y: 0, width: width.rounded(), height: size.height)
        }
        // The keyboard does not change the width: the picture stays where it is, and is cut.
        let free = CGSize(width: size.width - edge * 2 - (isFull ? 0 : Self.column + 12), height: size.height - foot - Self.rowHeight - 11)
        let width = min(free.width, free.height * proportions)
        let height = width / proportions
        let start = isMirrored && !isFull ? edge + Self.column + 12 : edge
        let whole = CGRect(x: start + ((free.width - width) / 2).rounded(), y: ((free.height - height) / 2).rounded(), width: width.rounded(), height: height.rounded())
        guard keyboard > 0 else { return whole }
        return CGRect(x: whole.minX, y: 0, width: whole.width, height: max(60, min(whole.height, row.minY - 8)))
    }

    /// The only key left when the tools are hidden.
    var showTools: CGRect {
        let free = size.width - picture.maxX
        let x = isMirrored ? (free >= 52 ? (free - 44) / 2 : 8) : size.width - (free >= 52 ? (free + 44) / 2 : 52)
        return CGRect(x: x, y: 14, width: 44, height: 44)
    }

    /// Two columns beside the picture; a key that the keyboard would cover is not there.
    func key(_ key: Key) -> CGRect? {
        guard isLandscape, !isFull else { return nil }
        let end = keyboard > 0 ? row.minY - 8 : max(picture.maxY, size.height - foot - Self.rowHeight - 11)
        let start = isMirrored ? edge : size.width - edge - Self.column
        let gap = Self.column - Self.keyWidth * 2
        // On a small phone the first rows come closer to the top.
        let first: CGFloat = size.height < 390 ? 8 : 14
        let modes = first + 44 + gap, second = modes + 58 + gap, lane = second + 58 + gap
        func cell(_ column: Int, _ y: CGFloat, _ height: CGFloat) -> CGRect? {
            let rect = CGRect(x: start + CGFloat(column) * (Self.keyWidth + gap), y: y, width: Self.keyWidth, height: height)
            return rect.maxY <= end + 0.5 ? rect : nil
        }
        switch key {
        case .hide: return cell(0, first, 44)
        case .close: return cell(1, first, 44)
        case .trackpad: return cell(0, modes, 58)
        case .touch: return cell(1, modes, 58)
        case .drag: return cell(0, second, 58)
        case .right: return cell(1, second, 58)
        case .scroll: return keyboard > 0 ? nil : cell(0, lane, end - lane)
        case .screen: return keyboard > 0 ? nil : cell(1, lane, end - lane - 44 - 6)
        case .rotate: return keyboard > 0 ? nil : cell(1, end - 44, 44)
        }
    }
}
