import SwiftUI
import SwiftData
import TeleprompterCore

enum ScriptSortOrder: String, CaseIterable, Identifiable {
    case recentlyEdited
    case title
    case dateCreated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyEdited: return "Recently Edited"
        case .title: return "Title"
        case .dateCreated: return "Date Created"
        }
    }

    var descriptors: [SortDescriptor<Script>] {
        switch self {
        case .recentlyEdited: return [SortDescriptor(\Script.updatedAt, order: .reverse)]
        case .title: return [SortDescriptor(\Script.title), SortDescriptor(\Script.updatedAt, order: .reverse)]
        case .dateCreated: return [SortDescriptor(\Script.createdAt, order: .reverse)]
        }
    }
}

struct ScriptLibraryView: View {
    @Binding var path: [ScriptRoute]

    @Environment(\.modelContext) private var modelContext
    @State private var searchText = ""
    @AppStorage("library.sortOrder") private var sortOrder: ScriptSortOrder = .recentlyEdited

    var body: some View {
        ScriptListContent(searchText: searchText, sortOrder: sortOrder, path: $path)
            .navigationTitle("Prompter")
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search titles and text")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Sort By", selection: $sortOrder) {
                            ForEach(ScriptSortOrder.allCases) { order in
                                Text(order.title).tag(order)
                            }
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // The system paste button reads the clipboard only when
                    // tapped, so it never shows the "Allow Paste" prompt.
                    PasteButton(payloadType: String.self) { strings in
                        let text = strings.joined(separator: "\n")
                        Task { @MainActor in createScript(content: text) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("New Script from Clipboard")

                    Button {
                        createScript(content: "")
                    } label: {
                        Label("New Script", systemImage: "square.and.pencil")
                    }
                }
            }
    }

    private func createScript(content: String) {
        let script = Script(title: Script.suggestedTitle(for: content) ?? "", content: content)
        modelContext.insert(script)
        try? modelContext.save()
        path.append(.editor(script))
    }
}

/// The list itself. Separate so its `@Query` can be rebuilt when the search
/// text or sort order changes.
private struct ScriptListContent: View {
    @Binding var path: [ScriptRoute]
    let isSearching: Bool
    let searchText: String

    @Environment(\.modelContext) private var modelContext
    @Environment(PreferencesStore.self) private var preferences
    @Query private var scripts: [Script]

    @State private var scriptPendingDeletion: Script?
    @State private var scriptBeingRenamed: Script?
    @State private var renameText = ""

    init(searchText: String, sortOrder: ScriptSortOrder, path: Binding<[ScriptRoute]>) {
        _path = path
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.searchText = query
        self.isSearching = !query.isEmpty
        if query.isEmpty {
            _scripts = Query(sort: sortOrder.descriptors)
        } else {
            let predicate = #Predicate<Script> { script in
                script.title.localizedStandardContains(query) || script.content.localizedStandardContains(query)
            }
            _scripts = Query(filter: predicate, sort: sortOrder.descriptors)
        }
    }

    var body: some View {
        Group {
            if scripts.isEmpty {
                if isSearching {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    ContentUnavailableView {
                        Label("No Scripts", systemImage: "doc.text")
                    } description: {
                        Text("Create a script, or paste one from another app.")
                    } actions: {
                        Button("New Script") { createScript() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                List {
                    ForEach(scripts) { script in
                        NavigationLink(value: ScriptRoute.editor(script)) {
                            ScriptRow(script: script, wordsPerMinute: preferences.teleprompter.wordsPerMinute)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                scriptPendingDeletion = script
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                path.append(.setup(script))
                            } label: {
                                Label("Prompt", systemImage: "play.fill")
                            }
                            .tint(.accentColor)
                        }
                        .contextMenu {
                            Button {
                                path.append(.setup(script))
                            } label: {
                                Label("Prompt", systemImage: "play.fill")
                            }
                            Button {
                                renameText = script.title
                                scriptBeingRenamed = script
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            Button {
                                duplicate(script)
                            } label: {
                                Label("Duplicate", systemImage: "plus.square.on.square")
                            }
                            ShareLink(item: script.content, subject: Text(script.displayTitle)) {
                                Label("Share Text", systemImage: "square.and.arrow.up")
                            }
                            Divider()
                            Button(role: .destructive) {
                                scriptPendingDeletion = script
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .confirmationDialog(
            "Delete this script?",
            isPresented: Binding(
                get: { scriptPendingDeletion != nil },
                set: { if !$0 { scriptPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: scriptPendingDeletion
        ) { script in
            Button("Delete “\(script.displayTitle)”", role: .destructive) {
                delete(script)
            }
        } message: { _ in
            Text("This can't be undone. Videos you recorded are not affected.")
        }
        .alert(
            "Rename Script",
            isPresented: Binding(
                get: { scriptBeingRenamed != nil },
                set: { if !$0 { scriptBeingRenamed = nil } }
            )
        ) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) { scriptBeingRenamed = nil }
            Button("Save") {
                scriptBeingRenamed?.update(title: renameText.trimmingCharacters(in: .whitespacesAndNewlines))
                try? modelContext.save()
                scriptBeingRenamed = nil
            }
        }
    }

    private func createScript() {
        let script = Script()
        modelContext.insert(script)
        try? modelContext.save()
        path.append(.editor(script))
    }

    private func duplicate(_ script: Script) {
        let copy = Script(title: "\(script.displayTitle) Copy", content: script.content)
        modelContext.insert(copy)
        try? modelContext.save()
    }

    private func delete(_ script: Script) {
        path.removeAll { route in
            switch route {
            case .editor(let routed), .setup(let routed): return routed.id == script.id
            }
        }
        modelContext.delete(script)
        try? modelContext.save()
        scriptPendingDeletion = nil
    }
}

// MARK: - Rows

struct ScriptRow: View {
    let script: Script
    let wordsPerMinute: Double

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(script.displayTitle)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(script.preview)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: Theme.Spacing.s) {
                ScriptStatsLine(script: script, wordsPerMinute: wordsPerMinute)
                Spacer(minLength: 0)
                Text(script.updatedAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, Theme.Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

struct ScriptStatsLine: View {
    let script: Script
    let wordsPerMinute: Double

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            InfoChip(systemImage: "text.word.spacing", text: "\(script.wordCount.formatted()) \(script.wordCount == 1 ? "word" : "words")")
            InfoChip(systemImage: "clock", text: DurationFormatting.approximate(script.estimatedDuration(wordsPerMinute: wordsPerMinute)))
        }
    }
}
