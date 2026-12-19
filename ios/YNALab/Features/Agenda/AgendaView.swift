import SwiftData
import SwiftUI

struct AgendaView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \AgendaItem.start) private var all: [AgendaItem]
    @State private var day = Date.now
    @State private var editing: AgendaItem?
    @State private var creating = false

    private var items: [AgendaItem] { all.filter { Calendar.current.isDate($0.start, inSameDayAs: day) } }

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(title: "Agenda", subtitle: day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it_IT"))).capitalized)
            dayStrip
            ScrollView {
                LazyVStack(spacing: 12) {
                    if items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(Theme.gradient)
                            Text("Niente in programma").font(.headline).foregroundStyle(Theme.text)
                            Text("Tocca + per aggiungere un impegno").font(.footnote).foregroundStyle(Theme.secondaryText)
                        }
                        .padding(.top, 60)
                    }
                    ForEach(items) { item in
                        AgendaRow(item: item)
                            .onTapGesture { editing = item }
                            .contextMenu {
                                Button("Elimina", systemImage: "trash", role: .destructive) {
                                    withAnimation(Theme.spring) { context.delete(item) }
                                }
                            }
                            .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 90)
                .animation(Theme.spring, value: items.map(\.persistentModelID))
            }
            .scrollIndicators(.hidden)
        }
        .overlay(alignment: .bottomTrailing) {
            Button { creating = true } label: {
                Image(systemName: "plus").font(.title2.weight(.bold)).foregroundStyle(.black)
                    .frame(width: 58, height: 58).background(Circle().fill(Theme.gradient))
                    .shadow(color: Theme.accent.opacity(0.7), radius: 16)
            }
            .buttonStyle(.pressable)
            .padding(20)
        }
        .sheet(item: $editing) { AgendaEditor(item: $0, day: day) }
        .sheet(isPresented: $creating) { AgendaEditor(item: nil, day: day) }
    }

    private var dayStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(-3..<11, id: \.self) { offset in
                        let d = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
                        let selected = Calendar.current.isDate(d, inSameDayAs: day)
                        Button {
                            withAnimation(Theme.spring) { day = d }
                        } label: {
                            VStack(spacing: 4) {
                                Text(d.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "it_IT"))).uppercased())
                                    .font(.caption2.weight(.semibold))
                                Text(d.formatted(.dateTime.day())).font(.headline.monospacedDigit())
                            }
                            .foregroundStyle(selected ? .black : Theme.text)
                            .frame(width: 48, height: 58)
                            .background(RoundedRectangle(cornerRadius: 14).fill(selected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(.white.opacity(0.06))))
                        }
                        .buttonStyle(.pressable)
                        .id(offset)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(0, anchor: .center) }
        }
    }
}

struct AgendaRow: View {
    @Bindable var item: AgendaItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(item.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()))
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                .frame(width: 44, alignment: .leading)
                .padding(.top, 4)
            HStack(spacing: 12) {
                Capsule().fill(item.priority ? Theme.accent : Theme.primary).frame(width: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.headline).foregroundStyle(Theme.text)
                        .strikethrough(item.done, color: Theme.secondaryText)
                        .opacity(item.done ? 0.5 : 1)
                    if item.priority { Text("Priorità alta").font(.caption).foregroundStyle(Theme.accent) }
                    Text("\(item.start.formatted(date: .omitted, time: .shortened)) - \(item.end.formatted(date: .omitted, time: .shortened))")
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().strokeBorder((item.priority ? Theme.accent : Theme.primary).opacity(0.5)))
                        .foregroundStyle(item.priority ? Theme.accent : Theme.primary)
                }
                Spacer()
                Button {
                    Theme.tap()
                    withAnimation(Theme.spring) { item.done.toggle() }
                } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(item.done ? Theme.primary : Theme.secondaryText)
                        .symbolEffect(.bounce, value: item.done)
                }
                .buttonStyle(.pressable)
            }
            .glassCard(padding: 14, tint: item.priority ? Theme.accent : nil)
        }
    }
}
