import SwiftUI
import AppKit

@MainActor
final class QuickReviewWindowController: NSWindowController, NSWindowDelegate {
    private static var current: QuickReviewWindowController?

    static func show(service: LearningService) {
        if current == nil {
            let review = QuickReviewView(service: service, favorites: service.favorites) { current?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: review))
            window.title = L("Review 3 Words")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            let controller = QuickReviewWindowController(window: window)
            window.delegate = controller
            current = controller
        }
        NSApp.activate(ignoringOtherApps: true)
        current?.showWindow(nil)
        current?.window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Self.current = nil
    }
}

private struct QuickReviewView: View {
    let service: LearningService
    @ObservedObject var favorites: WordFavoriteStore
    let close: () -> Void
    @State private var includeRepeated = false
    @State private var cards: [QuickReviewCard] = []
    @State private var index = 0
    @State private var revealed = false
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var missed = Set<String>()

    var body: some View {
        VStack(spacing: 14) {
            if index < cards.count {
                let card = cards[index]
                HStack {
                    Label(LearningLanguageDisplay.name(for: card.language), systemImage: card.isFavorite ? "bookmark.fill" : "clock")
                    Spacer()
                    if index < cards.count - missed.count {
                        Text("\(index + 1) / \(cards.count - missed.count)").monospacedDigit()
                    } else {
                        Text(L("Review again"))
                    }
                }
                .foregroundStyle(.secondary)
                if !revealed { Spacer() }
                Text(card.word)
                    .font(.title.bold())
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                if revealed {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(card.definition)
                            if card.isFavorite, let example = favorites.records[card.id]?.example {
                                Divider()
                                Text(example).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    }
                    .id(index)
                    HStack {
                        Button(L("Review again")) { answer(card, remembered: false) }
                        Button(L("I remember")) { answer(card, remembered: true) }
                            .keyboardShortcut(.defaultAction)
                    }
                    .disabled(saving)
                } else {
                    Spacer()
                    Button(L("Show meaning")) { revealed = true }
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                Spacer()
                Image(systemName: cards.isEmpty ? "bookmark" : "checkmark.circle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                let emptyTitle = includeRepeated ? L("No words due") : L("No favorites due")
                Text(cards.isEmpty ? emptyTitle : L("Review complete")).font(.headline)
                if cards.isEmpty && favorites.records.isEmpty {
                    Text(L("Select the bookmark on a word card to save it on this Mac."))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Spacer()
                Button(L("Close"), action: close).keyboardShortcut(.defaultAction)
            }
            if index == 0 && !revealed && (includeRepeated || cards.count < 3) {
                Toggle(L("Include repeated lookups"), isOn: $includeRepeated)
                    .controlSize(.small)
            }
            if let error = errorMessage ?? favorites.errorMessage {
                Text(error)
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .padding(22)
        .frame(width: 380, height: 300)
        .onAppear { loadCards() }
        .onChange(of: includeRepeated) { _, _ in loadCards() }
        .onChange(of: Set(favorites.records.keys)) { _, keys in
            if cards.isEmpty || cards.dropFirst(index).contains(where: { $0.isFavorite && !keys.contains($0.id) }) {
                loadCards()
            }
        }
        .onReceive(service.historyDidDeleteRecords) {
            if cards.dropFirst(index).contains(where: { !$0.isFavorite }) { loadCards() }
        }
    }

    private func loadCards() {
        index = 0
        missed.removeAll()
        revealed = false
        do {
            cards = try service.reviewCards(includeRepeated: includeRepeated)
            errorMessage = nil
        } catch {
            cards = []
            errorMessage = L("Could not load review words.")
        }
    }

    private func answer(_ card: QuickReviewCard, remembered: Bool) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            guard await service.answer(card, remembered: remembered) else {
                errorMessage = L("Could not save changes.")
                return
            }
            errorMessage = nil
            // A missed word gets one more attempt without drawing any new words.
            if !remembered && missed.insert(card.id).inserted { cards.append(card) }
            index += 1
            revealed = false
        }
    }
}
