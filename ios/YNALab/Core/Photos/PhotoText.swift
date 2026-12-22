import Foundation

/// Numbers, sizes and dates of the photos, as an Italian would write them.
enum PhotoText {
    static let binNotice = "Va nel cestino di YNA Lab, non è ancora eliminata."

    static let months = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno",
                         "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]

    /// 1.380
    static func count(_ n: Int) -> String {
        var digits = String(abs(n))
        var groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        return (n < 0 ? "-" : "") + ([digits] + groups).joined(separator: ".")
    }

    /// 4,2 MB, 188 MB, 9,8 GB. `fine`: two decimals for the gigabytes under ten, where the bin counts them.
    static func size(_ bytes: Int64, fine: Bool = false) -> String {
        let parts = sizeParts(bytes, fine: fine)
        return "\(parts.number) \(parts.unit)"
    }

    static func sizeParts(_ bytes: Int64, fine: Bool = false) -> (number: String, unit: String) {
        let mega = Double(max(0, bytes)) / 1_000_000
        if mega < 0.05 { return (bytes > 0 ? "0,1" : "0", "MB") }
        if mega < 9.95 { return (decimal(mega, 1), "MB") }
        if mega < 999.5 { return (decimal(mega, 0), "MB") }
        let giga = mega / 1000
        if giga < 9.995, fine { return (decimal(giga, 2), "GB") }
        if giga < 99.95 { return (decimal(giga, 1), "GB") }
        return (count(Int(giga.rounded())), "GB")
    }

    /// 4,2 megabyte, for VoiceOver.
    static func spoken(_ bytes: Int64) -> String {
        let parts = sizeParts(bytes)
        return "\(parts.number) \(parts.unit == "GB" ? "gigabyte" : "megabyte")"
    }

    private static func decimal(_ value: Double, _ digits: Int) -> String {
        let power = [1.0, 10, 100][digits]
        let whole = Int((value * power).rounded())
        guard digits > 0, whole % Int(power) != 0 else { return count(whole / Int(power)) }
        var tail = String(whole % Int(power))
        while tail.count < digits { tail = "0" + tail }
        while tail.hasSuffix("0") { tail.removeLast() }
        return "\(whole / Int(power)),\(tail)"
    }

    /// 0:42, 4:10, 1:02:03
    static func length(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        let tail = twoDigits(s % 60)
        return s < 3600 ? "\(s / 60):\(tail)" : "\(s / 3600):\(twoDigits(s / 60 % 60)):\(tail)"
    }

    /// 14 agosto 2025
    static func day(_ date: Date?, calendar: Calendar = .current) -> String {
        guard let date else { return "Senza data" }
        let c = calendar.dateComponents([.day, .month, .year], from: date)
        return "\(c.day ?? 1) \(months[(c.month ?? 1) - 1]) \(c.year ?? 0)"
    }

    /// 20:47
    static func hour(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return "\(twoDigits(c.hour ?? 0)):\(twoDigits(c.minute ?? 0))"
    }

    /// 1 foto, 24 foto; 1 elemento, 11 elementi
    static func items(_ n: Int) -> String { n == 1 ? "1 elemento" : "\(count(n)) elementi" }

    private static func twoDigits(_ n: Int) -> String { n < 10 ? "0\(n)" : String(n) }
}
