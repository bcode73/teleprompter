import Foundation
import SwiftData

/// Adds a short how-to script the first time the app launches, so there is
/// something to try immediately without an onboarding flow.
enum SampleContent {
    private static let seededKey = "sampleContent.seeded.v1"

    static let welcomeTitle = "Welcome to Teleprompter"

    static let welcomeScript = """
    Hi there! This is a sample script, so you can try the teleprompter right away.

    Tap Prompt to open the setup screen. Choose Record Video to film yourself, or Prompter Only if you're using a teleprompter rig or just rehearsing.

    With Auto Scroll, the text moves at the speed you choose, measured in words per minute. You can change the speed while you read, pause with a tap, and drag the text to move it yourself.

    With Voice Follow, the script listens to you and moves only when you speak. Take a pause, and it waits for you. Skip a line, and it catches up once you've said a few words.

    Your scripts and videos stay on this iPhone. Nothing is uploaded anywhere.

    When you're ready, delete this script and write your own. Good luck with your recording!
    """

    @MainActor
    static func seedIfNeeded(in context: ModelContext, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: seededKey) else { return }
        defaults.set(true, forKey: seededKey)

        let existing = (try? context.fetchCount(FetchDescriptor<Script>())) ?? 0
        guard existing == 0 else { return }
        context.insert(Script(title: welcomeTitle, content: welcomeScript))
        try? context.save()
    }

    /// Removes scripts that were created but never given a title or text,
    /// e.g. after tapping New Script and backing out. Run at launch, when no
    /// screen can be showing them.
    @MainActor
    static func removeEmptyScripts(in context: ModelContext) {
        let descriptor = FetchDescriptor<Script>(predicate: #Predicate { script in
            script.title == "" && script.content == ""
        })
        guard let empty = try? context.fetch(descriptor), !empty.isEmpty else { return }
        for script in empty {
            context.delete(script)
        }
        try? context.save()
    }
}
