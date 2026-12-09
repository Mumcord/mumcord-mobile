// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

// Reactions and the emoji picker (mobile spec FR-5.122, FR-5.123; the rules are the desktop's,
// Mumcord spec 27). The engine applies an own reaction at once, merges quick taps and checks
// the limits again; the app only offers what is allowed.

/// Different emoji one message can carry (FR-27.43).
let maxReactionEmoji = 20

/// Different emoji the user can put on one message (FR-27.44).
let maxOwnReactions = 10

/// Chips shown before "+N" (FR-27.45).
let visibleChips = 10

/// The hand that shows the skin tones (U+270B raised hand): none, then tone 1 … 5.
let skinToneSwatches = ["✋", "✋🏻", "✋🏼", "✋🏽", "✋🏾", "✋🏿"]

/// Why an emoji cannot be added to a message now.
enum ReactionBlock: Equatable {
    case messageFull
    case personFull
}

/// Why the user cannot react with `emoji` to a message with `reactions`, or nil when they can.
/// Taking an own reaction back is always possible.
func reactionBlock(_ reactions: [Reaction], emoji: String) -> ReactionBlock? {
    let chip = reactions.first { $0.emoji == emoji }
    if chip?.own == true { return nil }
    if chip == nil && reactions.count >= maxReactionEmoji { return .messageFull }
    if reactions.filter(\.own).count >= maxOwnReactions { return .personFull }
    return nil
}

extension EmojiInfo {
    /// The emoji with skin tone `tone` (0 none, 1 … 5), where it has one (FR-27.11).
    func toned(_ tone: Int) -> String {
        tone >= 1 && tone <= tones.count ? tones[tone - 1] : emoji
    }
}

extension ChatMessage {
    /// Whether the user's own reaction with `emoji` is on the message.
    func reactedWith(_ emoji: String) -> Bool {
        reactions.contains { $0.emoji == emoji && $0.own }
    }
}

/// The emoji picker over the chat: for a reaction to `messageId`, with a search when `query`
/// is not blank.
struct EmojiPickerLocal: Equatable {
    let messageId: String
    var query = ""
    /// The search results of `query`; nil while there is no search or it is on its way.
    var results: [EmojiInfo]?
}

/// What the picker and the quick row know about emoji; read when they first open.
struct EmojiLocal: Equatable {
    /// Every emoji by category, in `language`; nil until it was read.
    var catalog: EmojiCatalog?
    var language = ""
    /// The six emoji of the quick row.
    var quick: [EmojiInfo] = []
    /// "Recently used", most recent first.
    var recent: [EmojiInfo] = []
    /// The names of skin tone 1 … 5.
    var toneNames: [String] = []
    /// Names of the emoji in reaction chips, for VoiceOver.
    var names: [String: String] = [:]
}

/// A chip under a message, as it is drawn.
struct ReactionChip: Equatable {
    let emoji: String
    let count: Int
    let own: Bool
    /// The emoji's name in the app's language ("thumbs up"); the emoji itself until it is known.
    let name: String
}

/// The chips under a message. `hidden` chips follow behind "+N" unless `expanded`; `canChange`
/// is false while the server is not connected or the message cannot get reactions, then the
/// chips only show.
struct ReactionRow: Equatable {
    let chips: [ReactionChip]
    let hidden: Int
    let expanded: Bool
    let canChange: Bool
}

/// The chips of `message` as they are drawn, or nil when it has none.
func reactionRow(_ message: ChatMessage, names: [String: String], expanded: Bool, connected: Bool) -> ReactionRow? {
    // A deleted message shows its placeholder only (FR-27.48).
    if message.reactions.isEmpty || message.deleted { return nil }
    let all = message.reactions.map { ReactionChip(emoji: $0.emoji, count: Int($0.count), own: $0.own, name: names[$0.emoji] ?? $0.emoji) }
    let hidden = max(all.count - visibleChips, 0)
    return ReactionRow(
        chips: expanded || hidden == 0 ? all : Array(all.prefix(visibleChips)),
        hidden: hidden,
        expanded: expanded,
        canChange: connected && message.canReact
    )
}

/// An emoji of the quick row, with the skin tone applied.
struct QuickEmoji: Equatable {
    let emoji: String
    let name: String
    /// The user already reacted with it; a tap takes it back.
    let own: Bool
    /// Why it cannot be added now, or nil.
    let blocked: ReactionBlock?
}

/// The quick row of `message`: the six emoji in skin tone `tone`. Empty when it cannot get a
/// reaction now.
func quickRow(_ message: ChatMessage, emoji: EmojiLocal, tone: Int, connected: Bool) -> [QuickEmoji] {
    guard connected, message.canReact else { return [] }
    return emoji.quick.map { info in
        let toned = info.toned(tone)
        return QuickEmoji(emoji: toned, name: emojiLabel(info, tone: tone, toneNames: emoji.toneNames), own: message.reactedWith(toned), blocked: reactionBlock(message.reactions, emoji: toned))
    }
}

/// "thumbs up: medium skin tone", as the engine names a toned emoji.
func emojiLabel(_ info: EmojiInfo, tone: Int, toneNames: [String]) -> String {
    guard tone >= 1, tone <= info.tones.count, tone <= toneNames.count else { return info.name }
    return "\(info.name): \(toneNames[tone - 1])"
}

/// The language emoji names and the search use: the app's language, English when it has none.
func currentEmojiLanguage() -> String {
    appLanguage(of: Bundle.main.preferredLocalizations.first ?? "en") ?? "en"
}

/// The emoji data that does not need a connection; the bridge's functions in the app, a fixed
/// list in tests.
protocol EmojiData: Sendable {
    func catalog(language: String) -> EmojiCatalog
    func name(_ emoji: String, language: String) -> String
    func toneNames(language: String) -> [String]
}

struct BridgeEmojiData: EmojiData {
    func catalog(language: String) -> EmojiCatalog { emojiCatalog(language: language) }
    func name(_ emoji: String, language: String) -> String { emojiName(emoji: emoji, language: language) }
    func toneNames(language: String) -> [String] { emojiToneNames(language: language) }
}

extension EmojiLocal {
    /// The same, for names in `language`: what was read in another language is dropped.
    func forLanguage(_ language: String) -> EmojiLocal {
        if language == self.language { return self }
        var next = EmojiLocal()
        next.language = language
        return next
    }
}

extension ChatLocal {
    /// The chips of the message `messageId` changed; the message stays where it is.
    func reactionsChanged(_ messageId: String, _ reactions: [Reaction]) -> ChatLocal {
        guard let index = messages.firstIndex(where: { $0.id == messageId }) else { return self }
        var next = self
        next.messages[index].reactions = reactions
        return next
    }
}
