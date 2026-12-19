import SwiftUI
import SwiftData
import TeleprompterCore

/// Write, paste and edit a script. Changes are saved automatically: the text
/// is written to the model as you type, and word counts plus the database
/// save happen shortly after you pause, when you leave, and when the app
/// goes to the background.
struct ScriptEditorView: View {
    let script: Script

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PreferencesStore.self) private var preferences

    @State private var title: String
    @State private var text: String
    @State private var wordCount: Int
    @State private var saveTask: Task<Void, Never>?
    @State private var hasUnsavedChanges = false
    @State private var showDeleteConfirmation = false
    @State private var isDeleted = false

    init(script: Script) {
        self.script = script
        _title = State(initialValue: script.title)
        _text = State(initialValue: script.content)
        _wordCount = State(initialValue: script.wordCount)
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Title", text: $title, axis: .vertical)
                .font(.title2.bold())
                .lineLimit(1...3)
                .padding(.horizontal, 20)
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.xxs)
                .submitLabel(.done)
                .accessibilityLabel("Script title")

            ScriptTextView(text: $text, placeholder: "Start writing, or paste your script here…")
        }
        .background(Color(uiColor: .systemBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            statsBar
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ShareLink(item: text, subject: Text(script.displayTitle)) {
                        Label("Share Text", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        duplicate()
                    } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        Label("Delete Script", systemImage: "trash")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog("Delete this script?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete Script", role: .destructive) { deleteScript() }
        } message: {
            Text("This can't be undone. Videos you recorded are not affected.")
        }
        .onChange(of: text) { _, newValue in
            guard !isDeleted else { return }
            // Keep the model current immediately so the teleprompter always
            // shows the latest text; the heavier work is debounced.
            script.content = newValue
            scheduleCommit()
        }
        .onChange(of: title) { _, newValue in
            guard !isDeleted else { return }
            script.title = newValue
            scheduleCommit()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { commit() }
        }
        .onDisappear {
            commit()
        }
    }

    // MARK: - Stats bar

    private var statsBar: some View {
        let wordsPerMinute = preferences.teleprompter.wordsPerMinute
        let duration = ScriptStatistics.estimatedDuration(wordCount: wordCount, wordsPerMinute: wordsPerMinute)
        let trimmedIsEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(wordCount.formatted()) \(wordCount == 1 ? "word" : "words") · \(DurationFormatting.approximate(duration))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                HStack(spacing: 4) {
                    Image(systemName: hasUnsavedChanges ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill")
                    Text(hasUnsavedChanges ? "Saving…" : "Saved · at \(Int(wordsPerMinute)) wpm")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            NavigationLink(value: ScriptRoute.setup(script)) {
                Label("Prompt", systemImage: "play.fill")
                    .font(.headline)
                    .padding(.horizontal, Theme.Spacing.l)
                    .frame(minHeight: 44)
                    .foregroundStyle(.white)
                    .background(trimmedIsEmpty ? Color.gray : Color.accentColor, in: Capsule())
            }
            .disabled(trimmedIsEmpty)
            .simultaneousGesture(TapGesture().onEnded { commit() })
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
        .background(.bar)
    }

    // MARK: - Saving

    private func scheduleCommit() {
        hasUnsavedChanges = true
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            commit()
        }
    }

    private func commit() {
        saveTask?.cancel()
        saveTask = nil
        guard !isDeleted, hasUnsavedChanges else { return }
        let count = ScriptStatistics.countWords(in: text)
        script.title = title
        script.content = text
        script.wordCount = count
        script.updatedAt = .now
        wordCount = count
        try? modelContext.save()
        hasUnsavedChanges = false
    }

    // MARK: - Actions

    private func duplicate() {
        commit()
        let copy = Script(title: "\(script.displayTitle) Copy", content: text)
        modelContext.insert(copy)
        try? modelContext.save()
    }

    private func deleteScript() {
        isDeleted = true
        saveTask?.cancel()
        let script = self.script
        let context = modelContext
        dismiss()
        // Delete after the pop animation so no visible view reads the model.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            context.delete(script)
            try? context.save()
        }
    }
}
