import PhotosUI
import SwiftUI

/// The picture that speaks in a call: the user's photo or the drawn portrait.
struct FacePage: View {
    @Environment(AvatarStore.self) private var avatar
    @Environment(VoiceCatalog.self) private var voices
    @Environment(\.dismiss) private var dismiss
    @State private var picked: PhotosPickerItem?
    @State private var isLooking = false
    @State private var note: Note?

    /// What is wrong with the photo just chosen.
    private struct Note {
        let title: String
        let text: String
        /// The photo can be used all the same, with the mouth still.
        var face: Face?
    }

    var body: some View {
        @Bindable var avatar = avatar
        let isSpeaking = voices.playing != nil && !voices.isLoadingSample
        ScrollView {
            VStack(spacing: 14) {
                FaceRing(radius: 66, mood: isLooking ? .connecting : isSpeaking ? .speaking : .waiting,
                         level: { voices.level() }, face: note?.face ?? avatar.face)
                    .padding(.vertical, -6)
                    .accessibilityElement()
                    .accessibilityLabel(avatar.image == nil ? "Il ritratto disegnato" : "La tua foto")
                    .accessibilityAddTraits(.isImage)
                Text(status).type(.secondary).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                if let note { card(note) }
                keys
                RowGroup(inset: 14) {
                    Toggle(isOn: $avatar.movesMouth) {
                        Row("Muovi la bocca mentre parlo", detail: "La bocca segue la mia voce")
                    }
                    .toggleStyle(.neon)
                    .padding(.trailing, 14)
                }
                Text("La foto resta su questo iPhone.").type(.note).foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, 24)
            .animation(Theme.Motion.card, value: note?.title)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .top) { PageHeader("Volto di Claude") { dismiss() } }
        .page()
        .onChange(of: picked) { _, item in if let item { look(at: item) } }
        .onAppear { voices.refresh() }
        .onDisappear { voices.stop() }
    }

    private var status: String {
        if isLooking { return "Guardo la foto…" }
        return avatar.image == nil ? "Adesso c’è il disegno. Scegli una foto e sarà lei a parlare." : "In chiamata parlo con questo volto."
    }

    private var keys: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                PhotosPicker(selection: $picked, matching: .images, photoLibrary: .shared()) {
                    KeyLabel(avatar.image == nil ? "Scegli una foto" : "Cambia foto", .image)
                }
                .buttonStyle(.key(avatar.image == nil ? .lit : .normal))
                .disabled(isLooking)
                if avatar.image != nil {
                    Button {
                        note = nil
                        withAnimation(Theme.Motion.card) { avatar.remove() }
                    } label: { KeyLabel("Usa il disegno", .face) }
                        .buttonStyle(.key(.normal))
                }
            }
            if let voice = voices.voices.first(where: { $0.id == voices.chosen }) {
                let isPlaying = voices.playing != nil
                Button { isPlaying ? voices.stop() : voices.play(voice) } label: {
                    KeyLabel(isPlaying ? "Ferma" : "Fammi parlare", isPlaying ? .pause : .play)
                }
                .buttonStyle(.key(.normal, busy: voices.isLoadingSample))
            }
        }
    }

    private func card(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                Icon(.warning, size: 23).foregroundStyle(Theme.light)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title).type(.strong).foregroundStyle(Theme.text)
                    Text(note.text).type(.secondary).foregroundStyle(Theme.text2)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if let face = note.face {
                Button {
                    avatar.use(face)
                    self.note = nil
                    Haptics.success()
                } label: { KeyLabel("Usala a bocca ferma") }
                    .buttonStyle(.key(.normal, height: 48))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    private func look(at item: PhotosPickerItem) {
        picked = nil
        note = nil
        isLooking = true
        voices.stop()
        Task {
            defer { isLooking = false }
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                note = Note(title: "Non riesco ad aprire la foto", text: "Forse è ancora su iCloud: aprila nell’app Foto e riprova.")
                return
            }
            switch await avatar.look(at: data) {
            case .good(let face):
                avatar.use(face)
                Haptics.success()
            case .doubtful(let problem, let face):
                note = Self.note(problem, face: Face(image: face.image, geometry: face.geometry?.withStillMouth))
            case .refused(let problem):
                note = Self.note(problem, face: nil)
            }
        }
    }

    private static func note(_ problem: FacePoints.Problem, face: Face?) -> Note {
        switch problem {
        case .noFace: Note(title: "Non trovo un volto", text: "Scegli una foto con il viso di fronte e ben illuminato.", face: face)
        case .tooSmall: Note(title: "Il volto è troppo piccolo", text: "Serve una foto più da vicino.", face: face)
        case .turned: Note(title: "Il volto è girato di lato", text: "La bocca si muoverebbe male: meglio una foto di fronte.", face: face)
        case .mouthOpen: Note(title: "Qui la bocca è aperta", text: "Per farla parlare serve una foto con le labbra chiuse.", face: face)
        }
    }
}
