import AppIntents
import Foundation

// MARK: - Siri & Shortcuts App Intents (iOS / iPadOS)

struct OzOTVLaunchNotification {
    static let playChannelName = Notification.Name("ozotv.intent.playChannel")
    static let resumeWatchingName = Notification.Name("ozotv.intent.resumeWatching")
}

struct PlayChannelOnOzOTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Channel on OzOTV"
    static let description = IntentDescription("Opens OzOTV and tunes directly to a Live TV channel by name.")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Channel Name")
    var channelName: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let query = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        NotificationCenter.default.post(
            name: OzOTVLaunchNotification.playChannelName,
            object: nil,
            userInfo: ["channelName": query]
        )
        return .result(dialog: "Opening \(query) in OzOTV.")
    }
}

struct ResumeWatchingOnOzOTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Watching on OzOTV"
    static let description = IntentDescription("Opens OzOTV and resumes your most recent title.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NotificationCenter.default.post(name: OzOTVLaunchNotification.resumeWatchingName, object: nil)
        return .result(dialog: "Resuming playback in OzOTV.")
    }
}

struct OzOTVAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ResumeWatchingOnOzOTVIntent(),
            phrases: [
                "Resume watching on \(.applicationName)",
                "Continue watching on \(.applicationName)"
            ],
            shortTitle: "Resume Watching",
            systemImageName: "play.circle.fill"
        )
        AppShortcut(
            intent: PlayChannelOnOzOTVIntent(),
            phrases: [
                "Play a channel on \(.applicationName)"
            ],
            shortTitle: "Play Live Channel",
            systemImageName: "tv.fill"
        )
    }
}
