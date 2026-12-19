import PhotosUI
import SwiftUI

/// "Chiamate": call Claude on the PC or from the phone, and choose the photo used as Claude's face.
struct CallsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AvatarStore.self) private var avatar
    @State private var pickedItem: PhotosPickerItem?
    @State private var working = false
    @State private var showVoices = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                NeonTitle(title: "Chiamate", subtitle: model.online ? "Claude è pronto sul tuo PC" : "Il PC non risponde")
                PhotoAvatarView(mouth: 0, speaking: false, listening: model.online, size: 150)
                    .padding(.top, 24)
                    .padding(.bottom, 8)

                NeonCaption(text: "Chiama Claude")
                NeonGroup {
                    callRow(.pc, title: "Claude sul PC", detail: "Vede lo schermo del PC e lo usa per te", icon: "desktopcomputer", first: true)
                    callRow(.phone, title: "Claude dal telefono", detail: "Vede il tuo iPhone e ti guida", icon: "iphone")
                }
                .padding(.horizontal, 16)

                NeonCaption(text: "Voce di Claude")
                NeonGroup {
                    Button { showVoices = true } label: {
                        NeonRow(icon: "waveform", title: Speaker.voice.map { "\($0.name) · \(Speaker.qualityName($0))" } ?? "Voce italiana", first: true) {
                            Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                NeonCaption(text: "Volto di Claude")
                NeonGroup {
                    PhotosPicker(selection: $pickedItem, matching: .images) {
                        NeonRow(icon: "person.crop.circle", title: avatar.image == nil ? "Scegli una tua foto" : "Cambia foto", first: true) {
                            if working { ProgressView().tint(Theme.neon) } else {
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    if avatar.image != nil {
                        Button { avatar.remove() } label: {
                            NeonRow(icon: "trash", iconColor: Theme.danger, title: "Usa il volto predefinito", titleColor: Theme.danger)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                Text(avatar.problem ?? "Meglio una foto frontale, con la bocca chiusa e il viso ben illuminato. Resta solo su questo telefono.")
                    .font(.footnote)
                    .foregroundStyle(avatar.problem == nil ? Theme.secondaryText : Theme.danger)
                    .padding(.horizontal, 32)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $showVoices) { VoicePickerView() }
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task {
                working = true
                defer { working = false; pickedItem = nil }
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await avatar.set(image)
                }
            }
        }
    }

    private func callRow(_ kind: CallKind, title: String, detail: String, icon: String, first: Bool = false) -> some View {
        Button { model.overlay = .claudeCall(kind) } label: {
            HStack(spacing: 14) {
                Image(systemName: "phone.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.background)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.neon))
                    .neonGlow(radius: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Image(systemName: icon).foregroundStyle(Theme.neon)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(alignment: .top) {
                if !first { Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, 70) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(!model.online)
        .opacity(model.online ? 1 : 0.45)
    }
}
