import AppIntents

/// What Siri, Spotlight, the Shortcuts app and the Action button can ask to YNA Lab.
struct YNAShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.navy

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CallClaudeOnPC(), phrases: ["Chiama Claude con \(.applicationName)", "Chiama Claude sul PC con \(.applicationName)"],
                    shortTitle: "Chiama Claude sul PC", systemImageName: "phone.fill")
        AppShortcut(intent: CallClaudeFromPhone(), phrases: ["Chiama Claude dal telefono con \(.applicationName)"],
                    shortTitle: "Chiama Claude dal telefono", systemImageName: "iphone")
        AppShortcut(intent: AddAppointment(), phrases: ["Aggiungi un impegno a \(.applicationName)", "Nuovo impegno in \(.applicationName)"],
                    shortTitle: "Aggiungi un impegno", systemImageName: "calendar.badge.plus")
        AppShortcut(intent: OpenPCScreen(), phrases: ["Apri lo schermo del PC con \(.applicationName)", "Mostra il PC con \(.applicationName)"],
                    shortTitle: "Schermo del PC", systemImageName: "desktopcomputer")
        AppShortcut(intent: LockPC(), phrases: ["Blocca il PC con \(.applicationName)"],
                    shortTitle: "Blocca il PC", systemImageName: "lock.fill")
    }
}

struct CallClaudeOnPC: AppIntent {
    static let title: LocalizedStringResource = "Chiama Claude sul PC"
    static let description: IntentDescription? = IntentDescription("Una chiamata a voce con Claude, che può usare il computer.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.router.open(.call(.pc))
        return .result()
    }
}

struct CallClaudeFromPhone: AppIntent {
    static let title: LocalizedStringResource = "Chiama Claude dal telefono"
    static let description: IntentDescription? = IntentDescription("Una chiamata a voce con Claude per la giornata, le sveglie e quello che vedi sul telefono.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.router.open(.call(.phone))
        return .result()
    }
}

struct OpenPCScreen: AppIntent {
    static let title: LocalizedStringResource = "Apri lo schermo del PC"
    static let description: IntentDescription? = IntentDescription("Vedi e usa il computer dal telefono.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.router.open(.screen(0))
        return .result()
    }
}

struct AddAppointment: AppIntent {
    static let title: LocalizedStringResource = "Aggiungi un impegno"
    static let description: IntentDescription? = IntentDescription("Scritto o detto come viene: «dentista giovedì alle 15».")

    @Parameter(title: "Impegno", requestValueDialog: "Che cosa, e quando?")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Aggiungi \(\.$text)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let entry = QuickEntry(text, now: .now) else { throw $text.needsValueError("Dimmi che cosa e quando, per esempio: dentista giovedì alle 15.") }
        let app = AppModel.shared
        app.agenda.start()
        guard app.agenda.add(entry) else { return .result(dialog: "Non sono riuscito a salvarlo.") }
        return .result(dialog: "Aggiunto: \(entry.preview(now: .now)).")
    }
}

struct LockPC: AppIntent {
    static let title: LocalizedStringResource = "Blocca il PC"
    static let description: IntentDescription? = IntentDescription("Blocca lo schermo del computer.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let connection = AppModel.shared.connection
        connection.start()
        connection.kick()
        guard connection.isPaired else { return .result(dialog: "Prima collega il PC in YNA Lab.") }
        // From a closed app the address that works must still be found.
        for _ in 0..<40 where !connection.isOnline { try await Task.sleep(for: .milliseconds(150)) }
        guard connection.isOnline else { return .result(dialog: "Il PC non risponde.") }
        do {
            try await connection.client.action(.lock)
            return .result(dialog: "\(connection.pcName ?? "Il PC") è bloccato.")
        } catch BridgeError.offline {
            return .result(dialog: "Il PC non risponde.")
        } catch {
            return .result(dialog: "Non ci sono riuscito: il PC ha avuto un problema.")
        }
    }
}
