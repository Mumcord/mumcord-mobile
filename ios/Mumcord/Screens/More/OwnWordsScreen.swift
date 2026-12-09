// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

/// "Own words" of the content filter (FR-5.152): a field to add a word or phrase and the list
/// with a remove button per word. No mockup: built from the settings' field, list and note, as
/// on Android. The words are the user's own and shown as written, never masked.
struct OwnWordsScreen: View {
    let state: OwnWordsUiState
    let actions: MoreController

    var body: some View {
        VStack(spacing: 0) {
            MumcordAppBar(
                title: Strings.contentFilterOwnWords,
                onBack: actions.back,
                backLabel: Strings.contentFilterOwnWordsBack
            )
            ScrollView {
                VStack(alignment: .leading, spacing: MumcordSpace.s4) {
                    HStack(alignment: .bottom, spacing: MumcordSpace.s3) {
                        MumcordTextField(
                            value: state.draft,
                            onValueChange: actions.changeWordDraft,
                            label: Strings.contentFilterAddLabel,
                            placeholder: Strings.contentFilterAddPlaceholder,
                            error: state.refused ? Strings.contentFilterRefused : nil,
                            onSubmit: { if state.canAdd { actions.addOwnWord() } }
                        )
                        .accessibilityIdentifier("own-words-field")
                        MumcordButton(text: Strings.contentFilterAdd, icon: MumcordIcons.plus, action: actions.addOwnWord)
                            .disabled(!state.canAdd)
                            .accessibilityIdentifier("own-words-add")
                    }
                    .padding(.horizontal, MumcordSpace.s4)
                    if state.words.isEmpty {
                        MumcordNote(text: Strings.contentFilterEmpty)
                            .padding(.horizontal, MumcordSpace.s3)
                            .accessibilityIdentifier("own-words-empty")
                    } else {
                        MumcordList {
                            ForEach(Array(state.words.enumerated()), id: \.element) { index, word in
                                MumcordListRow(title: word, divider: index > 0, trailing: {
                                    MumcordIconButton(icon: MumcordIcons.x, label: Strings.contentFilterRemove(word)) {
                                        actions.removeOwnWord(word)
                                    }
                                    .accessibilityIdentifier("own-words-remove-\(word)")
                                })
                                .wrapping()
                            }
                        }
                    }
                    MumcordButton(
                        text: Strings.contentFilterImport,
                        style: .secondary,
                        icon: MumcordIcons.plus,
                        fullWidth: true,
                        action: actions.requestImportStandardWords
                    )
                    .padding(.horizontal, MumcordSpace.s4)
                    .accessibilityIdentifier("own-words-import")
                    MumcordNote(text: Strings.contentFilterNote)
                        .padding(.horizontal, MumcordSpace.s3)
                }
                .padding(.vertical, MumcordSpace.s4)
            }
        }
        .accessibilityIdentifier("own-words")
    }
}

/// Asks before "Import standard list" adds the built-in words to the own words, with their
/// number; says so when every one of them is an own word already.
struct ImportStandardWordsSheet: View {
    let count: Int
    let actions: MoreController

    var body: some View {
        SheetOverlay(title: Strings.contentFilterImportTitle, onDismiss: actions.cancelImportStandardWords) {
            if count == 0 {
                Paragraph(Strings.contentFilterImportNone)
                MumcordButton(text: Strings.actionClose, style: .secondary, fullWidth: true, action: actions.cancelImportStandardWords)
            } else {
                Paragraph(Strings.contentFilterImportMessage(count))
                MumcordButton(
                    text: Strings.contentFilterImportConfirm(count),
                    icon: MumcordIcons.plus,
                    fullWidth: true,
                    action: actions.confirmImportStandardWords
                )
                .accessibilityIdentifier("own-words-import-confirm")
                MumcordButton(text: Strings.actionCancel, style: .secondary, fullWidth: true, action: actions.cancelImportStandardWords)
            }
        }
    }
}
