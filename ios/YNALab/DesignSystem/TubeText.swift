import SwiftUI

/// Words bent from a single glass tube. Only for the great moments: the ringing alarm, ELIMINA and TIENI, the YNA sign.
struct TubeText: View {
    let text: String
    var height: CGFloat
    var width: CGFloat?
    var tone: Tone = .blue
    /// 0 is the glass switched off, 1 fully lit.
    var light: Double = 1
    /// Between letters, in hundredths of the height.
    var spacing: CGFloat = 20

    var body: some View {
        let outline = TubeLetters.path(text, height: height, spacing: spacing)
        let size = CGSize(width: TubeLetters.width(text, height: height, spacing: spacing), height: height)
        let stroke = width ?? height * 0.077
        LightCanvas(bleed: 40) { context, _ in
            if light < 1 { context.glass(outline, width: stroke) }
            if light > 0 {
                context.opacity = light
                context.tube(outline, width: stroke, tone: tone)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement()
        .accessibilityLabel(text)
    }
}

/// The alphabet of the tube: one stroke per letter, 100 units high.
enum TubeLetters {
    private static let letters: [Character: (width: CGFloat, path: String)] = [
        "0": (56, "M28 0C46 0 56 12 56 30L56 70C56 88 46 100 28 100C10 100 0 88 0 70L0 30C0 12 10 0 28 0Z"),
        "1": (24, "M0 20L17 3C20 0 24 1 24 6L24 100"),
        "2": (54, "M1 25C3 9 13 0 27 0C43 0 53 10 53 25C53 37 46 46 36 57L4 91C0 96 2 100 8 100L54 100"),
        "3": (54, "M2 20C5 7 14 0 27 0C42 0 51 9 51 23C51 37 41 46 24 46C43 46 54 56 54 72C54 89 43 100 27 100C12 100 3 92 0 78"),
        "4": (58, "M44 100L44 7C44 -1 38 -2 34 4L2 63C-1 69 1 73 7 73L58 73"),
        "5": (55, "M50 0L15 0C10 0 8 2 7 7L3 44C10 38 18 35 27 35C44 35 55 48 55 67C55 87 43 100 26 100C12 100 3 92 0 79"),
        "6": (55, "M45 0C18 10 0 36 0 67C0 88 11 100 27.5 100C44 100 55 87 55 68C55 50 44 38 28 38C14 38 4 47 1 60"),
        "7": (53, "M0 0L45 0C53 0 55 5 52 11L16 100"),
        "8": (56, "M28 46C14 46 5 37 5 23C5 9 14 0 28 0C42 0 51 9 51 23C51 37 42 46 28 46C11 46 0 57 0 73C0 89 11 100 28 100C45 100 56 89 56 73C56 57 45 46 28 46Z"),
        "9": (55, "M10 100C37 90 55 64 55 33C55 12 44 0 27.5 0C11 0 0 13 0 32C0 50 11 62 27 62C41 62 51 53 54 40"),
        ":": (2, "M1 32L1 36M1 68L1 72"),
        "A": (60, "M0 100L25 6C27 -2 33 -2 35 6L60 100M9 68L51 68"),
        "E": (46, "M46 0L9 0C3 0 0 3 0 9L0 91C0 97 3 100 9 100L46 100M0 49L38 49"),
        "I": (1, "M0 0L0 100"),
        "L": (42, "M0 0L0 91C0 97 3 100 9 100L42 100"),
        "M": (70, "M0 100L0 8C0 -1 6 -2 9 5L32 58C34 62 36 62 38 58L61 5C64 -2 70 -1 70 8L70 100"),
        "N": (56, "M0 100L0 8C0 -1 6 -2 10 5L46 95C50 102 56 101 56 92L56 0"),
        "T": (54, "M0 0L54 0M27 0L27 100"),
        "Y": (56, "M0 0L28 50L56 0M28 50L28 100"),
    ]

    static func width(_ text: String, height: CGFloat, spacing: CGFloat = 20) -> CGFloat {
        let widths = text.compactMap { letters[$0]?.width }
        return (widths.reduce(0, +) + spacing * CGFloat(max(0, widths.count - 1))) * height / 100
    }

    static func path(_ text: String, height: CGFloat, spacing: CGFloat = 20) -> Path {
        var out = Path()
        var x: CGFloat = 0
        for letter in text.compactMap({ letters[$0] }) {
            out.addPath(parse(letter.path), transform: CGAffineTransform(translationX: x, y: 0))
            x += letter.width + spacing
        }
        return out.applying(CGAffineTransform(scaleX: height / 100, y: height / 100))
    }

    /// M, L, C and Z with absolute coordinates.
    private static func parse(_ text: String) -> Path {
        var path = Path()
        for command in text.split(before: \.isLetter) {
            let n = command.dropFirst().split(separator: " ").compactMap { Double($0) }
            func p(_ i: Int) -> CGPoint { CGPoint(x: n[i], y: n[i + 1]) }
            switch command.first {
            case "M": path.move(to: p(0))
            case "L": path.addLine(to: p(0))
            case "C": path.addCurve(to: p(4), control1: p(0), control2: p(2))
            default: path.closeSubpath()
            }
        }
        return path
    }
}

private extension String {
    func split(before isStart: (Character) -> Bool) -> [Substring] {
        var parts: [Substring] = []
        var start = startIndex
        for i in indices where i != startIndex && isStart(self[i]) {
            parts.append(self[start..<i])
            start = i
        }
        parts.append(self[start...])
        return parts
    }
}
