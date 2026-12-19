import SwiftUI
import SwiftData
import TeleprompterCore

struct HomeView: View {
    let storageWarning: String?
    @Binding var path: [ScriptRoute]
    @Binding var selectedTab: AppTab

    @Environment(\.modelContext) private var modelContext
    @Environment(PreferencesStore.self) private var preferences
    @Environment(RecordingLibrary.self) private var recordings
    @Query(HomeView.recentScriptsDescriptor) private var recentScripts: [Script]

    nonisolated private static var recentScriptsDescriptor: FetchDescriptor<Script> {
        var descriptor = FetchDescriptor<Script>(sortBy: [SortDescriptor(\Script.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 6
        return descriptor
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                header

                if let storageWarning {
                    Label(storageWarning, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .card()
                }

                createCard

                pasteCard

                if let script = continueScript {
                    continueCard(script)
                }

                recentSection

                videosSummary
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.xxl)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Teleprompter")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day())
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(greeting)
                .font(.largeTitle.bold())
        }
        .padding(.top, Theme.Spacing.l)
        .accessibilityElement(children: .combine)
    }

    private var createCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Ready when you are")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                    Text("Write or paste a script, then read it on camera.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .accessibilityHidden(true)
            }

            Button {
                createScript(content: "")
            } label: {
                Label("New Script", systemImage: "square.and.pencil")
                    .font(.headline)
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(.white, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.Spacing.l)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    /// Uses the system paste button, which reads the clipboard only when
    /// tapped and therefore never shows the "Allow Paste" prompt.
    private var pasteCard: some View {
        HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Script on your clipboard?")
                    .font(.headline)
                Text("Paste it to create a new script.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Spacing.s)
            PasteButton(payloadType: String.self) { strings in
                let text = strings.joined(separator: "\n")
                Task { @MainActor in
                    createScript(content: text)
                }
            }
            .labelStyle(.titleAndIcon)
            .buttonBorderShape(.capsule)
        }
        .card()
    }

    private func continueCard(_ script: Script) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Pick up where you left off")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(script.displayTitle)
                .font(.headline)
                .lineLimit(2)
            ScriptStatsLine(script: script, wordsPerMinute: preferences.teleprompter.wordsPerMinute)
            HStack(spacing: Theme.Spacing.s) {
                Button {
                    path.append(.setup(script))
                } label: {
                    Label("Prompt", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    path.append(.editor(script))
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, Theme.Spacing.xxs)
        }
        .card()
    }

    @ViewBuilder
    private var recentSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("Recent Scripts")
                    .font(.title3.bold())
                Spacer()
                if !recentScripts.isEmpty {
                    Button("See All") { selectedTab = .scripts }
                        .font(.subheadline.weight(.semibold))
                }
            }

            if recentScripts.isEmpty {
                VStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "doc.text")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("Your scripts will appear here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.xl)
                .card()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recentScripts.prefix(5).enumerated()), id: \.element.id) { index, script in
                        if index > 0 { Divider().padding(.leading, Theme.Spacing.m) }
                        Button {
                            path.append(.editor(script))
                        } label: {
                            ScriptRow(script: script, wordsPerMinute: preferences.teleprompter.wordsPerMinute)
                                .padding(.horizontal, Theme.Spacing.m)
                                .padding(.vertical, Theme.Spacing.s)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            }
        }
    }

    private var videosSummary: some View {
        Button {
            selectedTab = .videos
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: "play.rectangle.on.rectangle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your Videos")
                        .font(.headline)
                    Text(videosSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private var continueScript: Script? {
        recentScripts
            .filter { $0.lastPromptedAt != nil }
            .max { ($0.lastPromptedAt ?? .distantPast) < ($1.lastPromptedAt ?? .distantPast) }
    }

    private var videosSubtitle: String {
        let count = recordings.items.count
        if count == 0 { return "No recordings yet" }
        let noun = count == 1 ? "video" : "videos"
        return "\(count) \(noun) · \(DurationFormatting.fileSize(recordings.totalSize))"
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Hello"
        }
    }

    private func createScript(content: String) {
        let script = Script(title: Script.suggestedTitle(for: content) ?? "", content: content)
        modelContext.insert(script)
        try? modelContext.save()
        path.append(.editor(script))
    }
}
