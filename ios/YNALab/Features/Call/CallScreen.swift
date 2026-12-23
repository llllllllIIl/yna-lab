import SwiftUI

/// The call on the whole screen: what Claude sees, its face, its words, one card and the keys.
struct CallScreen: View {
    @Environment(CallCenter.self) private var call
    @Environment(PCModel.self) private var pc
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Sheet: String, Identifiable {
        case chats, conversation
        var id: String { rawValue }
    }

    @State private var sheet: Sheet?
    @State private var isTyping = false
    @State private var draft = ""
    /// The user does not want to show the iPhone in this call.
    @State private var isPhoneDeclined = false
    @State private var cardHeight: (id: String, height: CGFloat)?
    @State private var ownScreens: [ScreenInfo] = []
    /// Two lines of light open and the face grows from where the call key was.
    @State private var isOpen = false
    @State private var lastTouchOfCard = Date.distantPast
    @ScaledMetric(relativeTo: .title3) private var speechScale: CGFloat = 1
    @ScaledMetric(relativeTo: .subheadline) private var heardHeight: CGFloat = 20

    var body: some View {
        // The kind stays the same while the screen slides away after the end of the call.
        CallKindHolder(kind: call.kind) { kind in
            GeometryReader { space in
                #if targetEnvironment(simulator)
                if FaceSamples.isBoard { FaceSamples.Board() } else { page(kind, in: space) }
                #else
                page(kind, in: space)
                #endif
            }
        }
        .background { Backdrop() }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .chats: CallChatsSheet()
            case .conversation: ConversationSheet(lines: call.scene.lines)
            }
        }
        .onAppear(perform: open)
        .onChange(of: call.scene.approval?.id) { old, new in
            guard new != nil, new != old, call.scene.approval?.outcome == nil else { return }
            // What waits for an answer must be seen.
            sheet = nil
            Haptics.warning()
        }
        .onChange(of: call.scene.state) { _, state in
            guard case .lost(let text) = state else { return }
            Haptics.warning()
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        .task(id: connection.isOnline) {
            guard connection.isOnline, pc.screens.isEmpty, let found = try? await connection.client.screens() else { return }
            ownScreens = found
        }
        .accessibilityAction(.escape) { call.isExpanded = false }
    }

    private func page(_ kind: CallKind, in space: GeometryProxy) -> some View {
        let scene = call.scene
        let card = CallCard(scene, kind: kind)
        // Phones with a home button have neither the island nor the home area.
        let isTall = space.safeAreaInsets.top > 30
        let headerTop: CGFloat = isTall ? 0 : 4
        let keysHeight = isTyping ? CallField.height : CallKeys.height
        let keysBottom: CGFloat = isTyping ? 8 : isTall ? 0 : 12
        let top = headerTop + CallHeader.height + 6
        let speech: CGFloat = isTall ? (card?.speech ?? 21) : 18
        let gap: CGFloat = card?.gap ?? 0
        var room = CallLayout.Room(width: space.size.width, top: top, bottom: space.size.height - keysBottom - keysHeight)
        if let card { room.card = cardHeight?.id == card.id ? cardHeight?.height ?? card.usualHeight : card.usualHeight }
        room.cardGap = gap
        room.hasPicture = kind == .pc || scene.sight == .camera
        room.isTyping = isTyping
        room.speech = CallCaptions.height(speech, scale: speechScale)
        room.heard = heardHeight
        room.radius = isTyping ? 49 : card?.radius(for: kind) ?? (kind == .pc ? 74 : 92)
        let plan = CallLayout(room)
        let rise: AnyTransition = reduceMotion ? .opacity : .offset(y: 24).combined(with: .opacity)
        let motion: Animation = reduceMotion ? .easeOut(duration: 0.2) : Theme.Motion.card

        return ZStack(alignment: .top) {
            floorLight(plan, top: top, width: space.size.width)
            VStack(spacing: 0) {
                CallHeader(kind: kind, scene: scene) { call.isExpanded = false }
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, headerTop)
                    .padding(.bottom, 6)
                if scene.sight == .camera {
                    CameraPicture(session: call.camera, opening: isOpen ? 1 : 0).frame(height: plan.picture)
                } else if kind == .pc {
                    CallPicture(screen: screen, isLost: FaceRing.Mood(scene) == .problem, opening: isOpen ? 1 : 0)
                        .frame(height: plan.picture)
                }
                face(plan, scene: scene)
                    .padding(.top, plan.ringTop)
                if plan.showsSpeech {
                    CallCaptions(scene: scene, size: speech, width: space.size.width - Theme.margin * 2, showsHeard: plan.showsHeard) { sheet = .conversation }
                        .padding(.top, CallLayout.captionTop)
                        .transition(.opacity)
                }
            }
            if kind == .pc, scene.sight != .camera {
                sideKeys.padding(.top, top + plan.picture + 14)
            }
            VStack(spacing: gap) {
                Spacer(minLength: 0)
                if let card {
                    cardView(card)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = (card.id, $0) }
                        .id(card.id)
                        .transition(rise)
                }
                keys(kind)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, keysBottom)
        }
        .frame(width: space.size.width, height: space.size.height, alignment: .top)
        .animation(motion, value: plan)
        .animation(motion, value: card?.id)
        .animation(Theme.Motion.panel, value: isTyping)
    }

    // MARK: Parts

    /// What the picture of the PC, or the ring, throws on the night behind.
    private func floorLight(_ plan: CallLayout, top: CGFloat, width: CGFloat) -> some View {
        let ring = (plan.radius ?? 0) * 1.52
        let hasPicture = plan.picture > 0
        let size = hasPicture ? CGSize(width: width * 1.6, height: 340) : CGSize(width: 500, height: 500)
        let y = hasPicture ? top + plan.picture : top + plan.ringTop + ring
        return FloorLight(strength: 0.42)
            .frame(width: size.width, height: size.height)
            .position(x: width / 2, y: y)
            .opacity(FaceRing.Mood(call.scene) == .problem ? 0.25 : isOpen ? 1 : 0)
    }

    @ViewBuilder private func face(_ plan: CallLayout, scene: CallScene) -> some View {
        if let radius = plan.radius {
            let mood = FaceRing.Mood(scene)
            FaceRing(radius: radius, mood: mood, level: mood == .speaking ? call.meter.claude : call.meter.user, pose: CallSamples.pose)
                .scaleEffect(isOpen ? 1 : 0.4)
                .opacity(isOpen ? 1 : 0)
                .contentShape(Circle())
                .onTapGesture {
                    guard mood == .speaking || mood == .thinking else { return }
                    Haptics.soft()
                    call.interrupt()
                }
                .accessibilityAddTraits(mood == .speaking || mood == .thinking ? .isButton : .isImage)
                .accessibilityHint(mood == .speaking || mood == .thinking ? "Ferma Claude" : "")
        }
    }

    /// The monitors on the left, the way to the remote screen on the right.
    private var sideKeys: some View {
        HStack(alignment: .top) {
            let screens = pc.screens.isEmpty ? ownScreens : pc.screens
            if screens.count > 1 {
                Segments(screens.map { (value: $0.index, title: "\($0.index + 1)") },
                         selection: Binding(get: { screen }, set: { call.look(at: .pc($0)) }))
                    .frame(width: CGFloat(screens.count) * 43 + 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Schermo del PC")
            }
            Spacer()
            IconKey(.expand, "Usa lo schermo del PC") {
                router.open(.screen(screen))
                call.isExpanded = false
            }
        }
        .padding(.horizontal, Theme.margin)
        .opacity(isTyping ? 0 : 1)
        .allowsHitTesting(!isTyping)
    }

    @ViewBuilder private func cardView(_ card: CallCard) -> some View {
        switch card {
        case .approval(let approval):
            ApprovalCard(approval: approval, isMuted: call.scene.isMuted, showsDetails: CallSamples.showsDetails) { allow in
                lastTouchOfCard = .now
                Haptics.soft()
                call.answer(allow)
            }
        case .lost(let text): LostCard(text: text) { call.retry() }
        case .chat(let chat): ChatCardView(card: chat)
        case .phone: PhoneCard(scene: call.scene, look: { call.look(at: $0) }, isDeclined: $isPhoneDeclined)
        case .day: DayCard()
        }
    }

    @ViewBuilder private func keys(_ kind: CallKind) -> some View {
        if isTyping {
            CallField(text: $draft) {
                call.say(draft.trimmingCharacters(in: .whitespacesAndNewlines))
                draft = ""
            } close: {
                isTyping = false
            }
            .transition(.opacity)
        } else {
            CallKeys(isMuted: call.scene.isMuted) {
                Haptics.selection()
                call.mute(!call.scene.isMuted)
            } write: {
                isTyping = true
            } chats: {
                sheet = .chats
            } hangUp: {
                // A finger that was going to the card must not end the call.
                guard Date.now.timeIntervalSince(lastTouchOfCard) > 0.4 else { return }
                call.hangUp()
            }
            .transition(.opacity)
        }
    }

    private var screen: Int {
        if case .pc(let index) = call.scene.sight { index } else { 0 }
    }

    private func open() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.22) : .spring(response: 0.5, dampingFraction: 0.85)) { isOpen = true }
        if call.scene.state == .connecting { Haptics.soft() }
        if CallSamples.scene(LaunchOptions.step) != nil {
            call.meter.claude = { CallSamples.murmur(at: Date().timeIntervalSinceReferenceDate) }
            call.meter.user = { 0.5 * CallSamples.murmur(at: Date().timeIntervalSinceReferenceDate) }
        }
        switch CallSamples.start {
        case .keyboard: isTyping = true
        case .chats: sheet = .chats
        case .conversation: sheet = .conversation
        case .declined: isPhoneDeclined = true
        case .reduced: call.isExpanded = false
        case .covered:
            router.open(.screen(0))
            call.isExpanded = false
        case nil: break
        }
    }
}

/// Remembers the last kind of call, so that the screen does not change while it leaves.
private struct CallKindHolder<Content: View>: View {
    let kind: CallKind?
    @ViewBuilder let content: (CallKind) -> Content
    @State private var last: CallKind?

    var body: some View {
        content(kind ?? last ?? .pc)
            .onChange(of: kind, initial: true) { _, new in if let new { last = new } }
    }
}
