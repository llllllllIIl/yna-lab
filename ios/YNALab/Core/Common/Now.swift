import Foundation

/// The current time for everything the user sees. In the pictures taken on the simulator it is always 9:41,
/// like the clock in the status bar.
enum Now {
    private static let launch = Date()

    static var date: Date {
        guard LaunchOptions.demo else { return Date() }
        let morning = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: launch) ?? launch
        return morning.addingTimeInterval(Date().timeIntervalSince(launch))
    }
}
