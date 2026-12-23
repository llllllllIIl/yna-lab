import SwiftUI

/// The morning call, the ringtone, the snooze, and a real try.
struct AlarmsPage: View {
    @Environment(AlarmService.self) private var alarms
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Sveglie") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if alarms.isRefused { AlarmPermissionCard() }
                    AlarmChoices(showsSnooze: true)
                    Text(alarms.isCall
                         ? "Quando rispondi, Claude ti racconta la giornata e le chat di ieri. Serve il PC acceso: se non risponde, l'iPhone ti legge l'agenda."
                         : "Le sveglie suonano senza chiamata. Il secondo tasto le fa suonare di nuovo dopo \(alarms.snoozeMinutes) minuti.")
                        .type(.note).foregroundStyle(Theme.text2)
                    Text("Il volume è quello della suoneria dell'iPhone, in Impostazioni, Suoni. Suonano anche in silenzioso e con un Focus attivo.")
                        .type(.note).foregroundStyle(Theme.text2)
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 12)
            }
        }
        .page()
    }
}
