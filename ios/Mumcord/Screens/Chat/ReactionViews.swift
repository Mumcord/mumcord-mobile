// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI

private let chipHeight: CGFloat = 32
/// The chip is drawn smaller than it reacts to: the touch area is the minimum size of a target.
private let touchSize: CGFloat = 44
private let ownTint = 0.18
private let blockedOpacity = 0.4
private let gridHeight: CGFloat = 320

/// An emoji in the system's emoji font, growing with the text size.
private struct EmojiText: View {
    let emoji: String
    let size: CGFloat
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    init(_ emoji: String, size: CGFloat = 22) {
        self.emoji = emoji
        self.size = size
    }

    var body: some View {
        Text(verbatim: emoji).font(.system(size: size * scale))
    }
}

/// The chips under a message (FR-5.122): emoji and count, tinted where the user reacted. A tap
/// adds or takes back the own reaction, holding a chip lists who reacted. More than ten chips
/// fold behind "+N"; "+" opens the picker. Without a connection the chips only show.
struct ReactionChips: View {
    let messageId: String
    let row: ReactionRow
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        FlowLayout(spacing: MumcordSpace.s1) {
            ForEach(row.chips, id: \.emoji) { chip in
                ChipFrame(own: chip.own) {
                    EmojiText(chip.emoji, size: 17)
                    LineText(String(chip.count), style: .smallStrong, color: chip.own ? colors.accentText : colors.textSecondary)
                }
                .onTapGesture { if row.canChange { actions.react(messageId, emoji: chip.emoji) } }
                .onLongPressGesture { actions.openReactions(messageId) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: chip.own ? Strings.reactionsChipOwn(chip.name, chip.count) : Strings.reactionsChip(chip.name, chip.count)))
                .accessibilityAddTraits(chip.own ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(Text(verbatim: row.canChange ? (chip.own ? Strings.reactionsRemoveOwn : Strings.reactionsAddOwn) : Strings.reactionsNotConnected))
                .accessibilityAction { if row.canChange { actions.react(messageId, emoji: chip.emoji) } }
                .accessibilityAction(named: Text(verbatim: Strings.reactionsView)) { actions.openReactions(messageId) }
                .accessibilityIdentifier("reaction-chip")
            }
            if row.hidden > 0 {
                let label = row.expanded ? Strings.reactionsShowFewer : Strings.reactionsShowMore(row.hidden)
                ChipFrame(own: false) {
                    LineText(row.expanded ? Strings.reactionsShowFewer : "+\(row.hidden)", style: .smallStrong, color: colors.textSecondary)
                }
                .onTapGesture { actions.toggleChips(messageId) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: label))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { actions.toggleChips(messageId) }
                .accessibilityIdentifier("reaction-more-chips")
            }
            if row.canChange {
                ChipFrame(own: false) {
                    MumcordIcon(icon: MumcordIcons.plus, label: nil, tint: colors.textSecondary, size: MumcordSize.iconSm)
                }
                .onTapGesture { actions.openPicker(messageId) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: Strings.reactionsReact))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { actions.openPicker(messageId) }
                .accessibilityIdentifier("reaction-add-chip")
            }
        }
    }
}

/// One chip: a capsule of 32 pt in a touch area of 44 pt.
private struct ChipFrame<Content: View>: View {
    let own: Bool
    @ViewBuilder let content: Content
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        HStack(spacing: MumcordSpace.s1) { content }
            .padding(.horizontal, MumcordSpace.s2)
            .frame(minWidth: chipHeight, minHeight: chipHeight)
            .background(own ? colors.accent.opacity(ownTint) : colors.bgElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(own ? colors.accent : colors.border, lineWidth: 1))
            .frame(minWidth: touchSize, minHeight: touchSize)
            .contentShape(Rectangle())
    }
}

/// The quick row at the top of the message actions (FR-27.24): the six most-used emoji with the
/// skin tone, tinted where the user reacted, and "More reactions" for the picker.
struct QuickReactionRow: View {
    let messageId: String
    let quick: [QuickEmoji]
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        HStack(spacing: 0) {
            ForEach(quick, id: \.emoji) { emoji in
                Button(action: { actions.react(messageId, emoji: emoji.emoji) }, label: {
                    EmojiText(emoji.emoji, size: 26)
                        .frame(width: touchSize, height: touchSize)
                        .background(emoji.own ? colors.accent.opacity(ownTint) : Color.clear, in: Circle())
                })
                .buttonStyle(.plain)
                .opacity(emoji.blocked == nil ? 1 : blockedOpacity)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(verbatim: emoji.name))
                .accessibilityAddTraits(emoji.own ? .isSelected : [])
                .accessibilityValue(Text(verbatim: emoji.blocked.map(blockText) ?? ""))
                .accessibilityIdentifier("quick-reaction")
            }
            Button(action: { actions.openPicker(messageId) }, label: {
                MumcordIcon(icon: MumcordIcons.plus, label: nil, tint: colors.textSecondary, size: MumcordSize.iconMd)
                    .frame(width: touchSize, height: touchSize)
                    .background(colors.bgElevated, in: Circle())
            })
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Text(verbatim: Strings.reactionsMore))
            .accessibilityIdentifier("quick-reaction-more")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: Strings.reactionsQuickRow))
    }
}

func blockText(_ block: ReactionBlock) -> String {
    switch block {
    case .messageFull: Strings.reactionsMessageFull
    case .personFull: Strings.reactionsPersonFull
    }
}

/// One section of the picker's grid.
private struct PickerSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let emoji: [EmojiInfo]
}

func emojiCategoryTitle(_ category: EmojiCategory) -> String {
    switch category {
    case .smileys: Strings.emojiCategorySmileys
    case .people: Strings.emojiCategoryPeople
    case .animals: Strings.emojiCategoryAnimals
    case .food: Strings.emojiCategoryFood
    case .activities: Strings.emojiCategoryActivities
    case .travel: Strings.emojiCategoryTravel
    case .objects: Strings.emojiCategoryObjects
    case .symbols: Strings.emojiCategorySymbols
    case .flags: Strings.emojiCategoryFlags
    }
}

/// The emoji picker for a reaction (FR-5.123): a search in the app's language and English, the
/// categories with "Recently used" first, and the skin tone, which applies everywhere. Picking
/// an emoji reacts and closes the picker.
struct EmojiPickerSheet: View {
    let message: ChatMessage
    let query: String
    let results: [EmojiInfo]?
    let recent: [EmojiInfo]
    let catalog: EmojiCatalog?
    let tone: Int
    let toneNames: [String]
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    private var sections: [PickerSection] {
        var parts: [PickerSection] = []
        if !recent.isEmpty {
            parts.append(PickerSection(id: "recent", title: Strings.emojiCategoryRecent, icon: "🕘", emoji: recent))
        }
        for section in catalog?.sections ?? [] {
            parts.append(PickerSection(
                id: "\(section.category)",
                title: emojiCategoryTitle(section.category),
                icon: section.emoji.first?.emoji ?? "",
                emoji: section.emoji
            ))
        }
        return parts
    }

    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        SheetOverlay(title: Strings.reactionsReact, onDismiss: actions.dismissSheet) {
            MumcordTextField(
                value: query,
                onValueChange: actions.searchEmoji,
                label: Strings.emojiSearch,
                placeholder: Strings.emojiSearch,
                submitLabel: .search,
                trailingIcon: MumcordIcons.search
            )
            .accessibilityIdentifier("emoji-picker-search")
            ScrollViewReader { reader in
                VStack(alignment: .leading, spacing: MumcordSpace.s1) {
                    if !searching {
                        // The category tabs: a tap scrolls the grid to its category.
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: MumcordSpace.s1) {
                                ForEach(sections) { section in
                                    Button(action: { withAnimation { reader.scrollTo(section.id, anchor: .top) } }, label: {
                                        EmojiText(section.icon).frame(width: touchSize, height: touchSize)
                                    })
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text(verbatim: section.title))
                                }
                            }
                        }
                    }
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: touchSize), spacing: 0)], alignment: .leading, spacing: 0) {
                            if let results {
                                section(results.isEmpty ? Strings.emojiNoResults : Strings.emojiSearchResults, id: "results", results)
                            } else if !searching {
                                ForEach(sections) { part in
                                    section(part.title, id: part.id, part.emoji)
                                }
                            }
                        }
                    }
                    .frame(height: gridHeight)
                    .accessibilityIdentifier("emoji-picker")
                }
            }
            SkinTones(tone: tone, toneNames: toneNames, actions: actions)
        }
        .accessibilityIdentifier("emoji-picker-sheet")
    }

    /// A heading over the whole width and its emoji; `id` is where a category tab scrolls to.
    private func section(_ title: String, id: String, _ emoji: [EmojiInfo]) -> some View {
        Section {
            cells(emoji)
        } header: {
            LineText(title, style: .captionStrong, color: theme.colors.textMuted)
                .padding(.top, MumcordSpace.s2)
                .padding(.bottom, MumcordSpace.s1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .id(id)
        }
    }

    private func cells(_ emoji: [EmojiInfo]) -> some View {
        ForEach(emoji, id: \.emoji) { info in
            let toned = info.toned(tone)
            let block = reactionBlock(message.reactions, emoji: toned)
            Button(action: { actions.react(message.id, emoji: toned) }, label: {
                EmojiText(toned)
                    .frame(width: touchSize, height: touchSize)
                    .background(message.reactedWith(toned) ? theme.colors.accent.opacity(ownTint) : Color.clear, in: Circle())
            })
            .buttonStyle(.plain)
            .opacity(block == nil ? 1 : blockedOpacity)
            .accessibilityLabel(Text(verbatim: emojiLabel(info, tone: tone, toneNames: toneNames)))
            .accessibilityValue(Text(verbatim: block.map(blockText) ?? ""))
            .accessibilityIdentifier("emoji-picker-item")
        }
    }
}

/// The six skin tones; the choice is saved for the whole app (FR-27.11).
private struct SkinTones: View {
    let tone: Int
    let toneNames: [String]
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: MumcordSpace.s1) {
            LineText(Strings.emojiSkinTone, style: .smallStrong, color: theme.colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                ForEach(skinToneSwatches.indices, id: \.self) { index in
                    let selected = index == tone
                    Button(action: { actions.setSkinTone(index) }, label: {
                        EmojiText(skinToneSwatches[index])
                            .frame(width: touchSize, height: touchSize)
                            .overlay { if selected { Circle().strokeBorder(theme.colors.accent, lineWidth: 2) } }
                    })
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text(verbatim: skinToneName(index, toneNames: toneNames)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("emoji-skin-tone")
                }
            }
        }
    }
}

/// "No skin tone", or the name of tone 1 … 5.
func skinToneName(_ tone: Int, toneNames: [String]) -> String {
    tone == 0 ? Strings.emojiNoSkinTone : (tone <= toneNames.count ? toneNames[tone - 1] : "")
}

/// "View reactions" (FR-5.122): per emoji who reacted, the user first as "You". Names are the
/// server's, shown as plain text. Reactions some history holder reported name that holder.
struct ReactionsSheet: View {
    let message: ChatMessage
    let names: [String: String]
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        SheetOverlay(title: Strings.reactionsTitle, onDismiss: actions.dismissSheet) {
            VStack(alignment: .leading, spacing: MumcordSpace.s3) {
                ForEach(message.reactions, id: \.emoji) { reaction in
                    let name = names[reaction.emoji] ?? reaction.emoji
                    let count = Int(reaction.count)
                    let label = reaction.own ? Strings.reactionsChipOwn(name, count) : Strings.reactionsChip(name, count)
                    let people = reaction.reactors.map { $0.own ? Strings.reactionsYou : $0.name }.joined(separator: ", ")
                    HStack(alignment: .top, spacing: MumcordSpace.s3) {
                        EmojiText(reaction.emoji, size: 26)
                        VStack(alignment: .leading, spacing: 0) {
                            LineText(String(count), style: .smallStrong, color: colors.textSecondary)
                            ParagraphText(people, style: .body, color: colors.text)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(label). \(people)"))
                }
                let reporters = Array(NSOrderedSet(array: message.reactions.flatMap(\.reporters))) as? [String] ?? []
                if let first = reporters.first {
                    ParagraphText(
                        reporters.count == 1 ? Strings.reactionsFromHistory(first) : Strings.reactionsFromHistoryMany(first),
                        style: .caption,
                        color: colors.textMuted
                    )
                }
            }
        }
        .accessibilityIdentifier("reactions-sheet")
    }
}
