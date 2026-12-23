import SwiftUI

/// Claude asks permission: what it wants to do, how to answer, the time left, and at the end how it went.
struct ApprovalCard: View {
    let approval: CallScene.Approval
    let isMuted: Bool
    let answer: (Bool) -> Void

    @State private var isMarkLit = false
    @State private var showsDetails: Bool
    @State private var detailsHeight: CGFloat = 40
    @AccessibilityFocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(approval: CallScene.Approval, isMuted: Bool, showsDetails: Bool = false, answer: @escaping (Bool) -> Void) {
        self.approval = approval
        self.isMuted = isMuted
        self.answer = answer
        _showsDetails = State(initialValue: showsDetails)
    }

    var body: some View {
        Group {
            if let outcome = approval.outcome { ending(outcome) } else { question }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(live: approval.outcome == nil)
        .background { RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).fill(Theme.night.opacity(0.72)) }
        .animation(Theme.Motion.card, value: approval.outcome)
        .animation(Theme.Motion.card, value: showsDetails)
        .accessibilityElement(children: .contain)
        .onAppear {
            guard approval.outcome == nil else { return }
            isFocused = true
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16).delay(0.18)) { isMarkLit = true }
        }
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                AttentionMark(tone: .violet)
                    .opacity(isMarkLit ? 1 : 0)
                    .frame(minHeight: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(approval.question).type(.strong).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(CallWords.howToAnswer(approval, isMuted: isMuted)).type(.note).foregroundStyle(Theme.text2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityFocused($isFocused)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 1)
            if let details = approval.details, !details.isEmpty { self.details(details) }
            answers
        }
        .padding(14)
        .overlay(alignment: .bottom) { TimeLeft(end: approval.expiresAt).padding(.horizontal, Theme.Radius.panel) }
    }

    /// The command itself, only for who wants to read it.
    private func details(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { showsDetails.toggle() } label: {
                HStack(spacing: 5) {
                    Text(showsDetails ? "Nascondi il comando" : "Vedi il comando").type(.key)
                    Icon(.down, size: 15).rotationEffect(.degrees(showsDetails ? 180 : 0))
                }
                .foregroundStyle(Theme.light)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -8)
            if showsDetails {
                ScrollView {
                    Text(text)
                        .font(.footnote.monospaced()).foregroundStyle(Theme.textOnLight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailsHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(104, detailsHeight))
                .background { RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Theme.deep) }
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1) }
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
        .padding(.leading, 17)
    }

    @ViewBuilder private var answers: some View {
        // Already answered, with a finger or with the voice: the PC has not confirmed yet.
        let given = approval.answer
        let allow = Button { answer(true) } label: { KeyLabel("Consenti") }
            .buttonStyle(.key(.lit, height: 48, busy: given == true)).disabled(given == false)
        let deny = Button { answer(false) } label: { KeyLabel("Nega") }
            .buttonStyle(.key(.normal, height: 48, busy: given == false)).disabled(given == true)
        if typeSize >= .xxxLarge {
            VStack(spacing: 10) {
                allow
                deny
            }
        } else {
            HStack(spacing: 10) {
                deny.frame(width: 112)
                allow
            }
        }
    }

    private func ending(_ outcome: CallScene.Approval.Outcome) -> some View {
        let words = CallWords.ending(outcome)
        return HStack(spacing: 11) {
            Icon(outcome == .allowed ? .check : outcome == .expired ? .clock : .close, size: 22)
                .foregroundStyle(outcome == .allowed ? Theme.light : Theme.text2)
            VStack(alignment: .leading, spacing: 2) {
                Text(words.title).type(.strong).foregroundStyle(Theme.text)
                if let text = words.text { Text(text).type(.note).foregroundStyle(Theme.text2) }
            }
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}

/// In the last twenty seconds a line under the card gets shorter.
private struct TimeLeft: View {
    let end: Date
    private static let shownFor = 20.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1 / 30)) { _ in
            let left = end.timeIntervalSince(Now.date)
            GeometryReader { space in
                Capsule().fill(Theme.neon)
                    .frame(width: space.size.width * CGFloat(min(1, max(0, left / Self.shownFor))), height: 2)
            }
            .frame(height: 2)
            .opacity(left < Self.shownFor ? 1 : 0)
        }
        .accessibilityHidden(true)
    }
}
