import XCTest
@testable import YNALab

final class VoiceConsentTests: XCTestCase {
    func testClearAnswers() {
        XCTAssertEqual(VoiceConsent.parse("Sì"), true)
        XCTAssertEqual(VoiceConsent.parse("si vai pure"), true)
        XCTAssertEqual(VoiceConsent.parse("ok procedi"), true)
        XCTAssertEqual(VoiceConsent.parse("No"), false)
        XCTAssertEqual(VoiceConsent.parse("aspetta un attimo"), false)
    }

    func testAmbiguousIsNil() {
        XCTAssertNil(VoiceConsent.parse("sì però no"))
        XCTAssertNil(VoiceConsent.parse("forse sì"))
        XCTAssertNil(VoiceConsent.parse("non lo so"))
        XCTAssertNil(VoiceConsent.parse(""))
    }
}

final class SpeechTextTests: XCTestCase {
    func testDropsCodePathsAndLinks() {
        let raw = "Fatto! Ho eseguito `Get-Process | Stop-Process -Name chrome` e salvato in C:\\Users\\mario\\note.txt. Dettagli su https://example.com/x\n```powershell\nGet-Process\n```\n**Tutto ok.**"
        XCTAssertEqual(SpeechText.clean(raw), "Fatto! Ho eseguito e salvato in Dettagli su Tutto ok.")
    }

    func testPlainSentenceIsUntouched() {
        XCTAssertEqual(SpeechText.clean("Chiudo Chrome e Discord, lascio aperto Claude."), "Chiudo Chrome e Discord, lascio aperto Claude.")
    }

    func testPermissionQuestionsAreInPlainWords() {
        XCTAssertEqual(SpeechText.permissionQuestion(tool: "PowerShell"), "Posso eseguire un comando sul PC?")
        XCTAssertEqual(SpeechText.permissionQuestion(tool: "mcp__ynalab__click"), "Posso cliccare sullo schermo?")
        XCTAssertEqual(SpeechText.permissionQuestion(tool: "qualcosa"), "Posso procedere?")
    }
}
