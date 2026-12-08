// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import app.mumcord.mobile.R
import app.mumcord.mobile.design.components.MumcordAppBar
import app.mumcord.mobile.design.components.MumcordButton
import app.mumcord.mobile.design.components.MumcordButtonStyle
import app.mumcord.mobile.design.components.MumcordIconButton
import app.mumcord.mobile.design.components.MumcordList
import app.mumcord.mobile.design.components.MumcordListRow
import app.mumcord.mobile.design.components.MumcordNote
import app.mumcord.mobile.design.components.MumcordTextField
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.tokens.MumcordSpace
import app.mumcord.mobile.ui.common.Paragraph
import app.mumcord.mobile.ui.common.SheetOverlay

const val OWN_WORDS_SCREEN_TEST_TAG = "own-words"
const val OWN_WORDS_FIELD_TEST_TAG = "own-words-field"
const val OWN_WORDS_ADD_TEST_TAG = "own-words-add"
const val OWN_WORDS_EMPTY_TEST_TAG = "own-words-empty"
const val OWN_WORDS_IMPORT_TEST_TAG = "own-words-import"
const val OWN_WORDS_IMPORT_CONFIRM_TEST_TAG = "own-words-import-confirm"

/** The test tag of the remove button of an own word. */
fun ownWordRemoveTestTag(word: String): String = "own-words-remove-$word"

/**
 * "Own words" of the content filter (FR-5.152): a field to add a word or phrase and the list
 * with a remove button per word. No mockup: built from the settings' field, list and note.
 * The words are the user's own and shown as written, never masked.
 */
@Composable
fun OwnWordsScreen(state: OwnWordsUiState, actions: MoreController, topInsets: WindowInsets) {
    Column(Modifier.fillMaxSize().testTag(OWN_WORDS_SCREEN_TEST_TAG)) {
        MumcordAppBar(
            title = stringResource(R.string.content_filter_own_words),
            onBack = actions::back,
            backContentDescription = stringResource(R.string.content_filter_own_words_back),
            windowInsets = topInsets,
        )
        Column(
            verticalArrangement = Arrangement.spacedBy(MumcordSpace.s4),
            modifier = Modifier.verticalScroll(rememberScrollState()).padding(vertical = MumcordSpace.s4),
        ) {
            Row(
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3),
                modifier = Modifier.padding(horizontal = MumcordSpace.s4),
            ) {
                MumcordTextField(
                    value = state.draft,
                    onValueChange = actions::changeWordDraft,
                    label = stringResource(R.string.content_filter_add_label),
                    placeholder = stringResource(R.string.content_filter_add_placeholder),
                    error = if (state.refused) stringResource(R.string.content_filter_refused) else null,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { if (state.canAdd) actions.addOwnWord() }),
                    modifier = Modifier.weight(1f).testTag(OWN_WORDS_FIELD_TEST_TAG),
                )
                MumcordButton(
                    text = stringResource(R.string.content_filter_add),
                    onClick = actions::addOwnWord,
                    icon = MumcordIcons.Plus,
                    enabled = state.canAdd,
                    modifier = Modifier.testTag(OWN_WORDS_ADD_TEST_TAG),
                )
            }
            if (state.words.isEmpty()) {
                MumcordNote(stringResource(R.string.content_filter_empty), Modifier.padding(horizontal = MumcordSpace.s3).testTag(OWN_WORDS_EMPTY_TEST_TAG))
            } else {
                MumcordList {
                    state.words.forEachIndexed { index, word ->
                        MumcordListRow(
                            title = word,
                            divider = index > 0,
                            wrapTitle = true,
                            trailing = {
                                MumcordIconButton(
                                    icon = MumcordIcons.X,
                                    contentDescription = stringResource(R.string.content_filter_remove, word),
                                    onClick = { actions.removeOwnWord(word) },
                                    modifier = Modifier.testTag(ownWordRemoveTestTag(word)),
                                )
                            },
                        )
                    }
                }
            }
            MumcordButton(
                text = stringResource(R.string.content_filter_import),
                onClick = actions::requestImportStandardWords,
                style = MumcordButtonStyle.Secondary,
                icon = MumcordIcons.Plus,
                modifier = Modifier.padding(horizontal = MumcordSpace.s4).fillMaxWidth().testTag(OWN_WORDS_IMPORT_TEST_TAG),
            )
            MumcordNote(stringResource(R.string.content_filter_note), Modifier.padding(horizontal = MumcordSpace.s3))
        }
    }
}

/**
 * Asks before "Import standard list" adds the built-in words to the own words, with their
 * number; says so when every one of them is an own word already.
 */
@Composable
fun ImportStandardWordsSheet(count: Int, actions: MoreController, topInsets: WindowInsets, bottomInsets: WindowInsets) {
    SheetOverlay(stringResource(R.string.content_filter_import_title), actions::cancelImportStandardWords, topInsets, bottomInsets) {
        if (count == 0) {
            Paragraph(stringResource(R.string.content_filter_import_none))
            MumcordButton(
                text = stringResource(R.string.action_close),
                onClick = actions::cancelImportStandardWords,
                style = MumcordButtonStyle.Secondary,
                modifier = Modifier.fillMaxWidth(),
            )
        } else {
            Paragraph(pluralStringResource(R.plurals.content_filter_import_message, count, count))
            MumcordButton(
                text = pluralStringResource(R.plurals.content_filter_import_confirm, count, count),
                onClick = actions::confirmImportStandardWords,
                icon = MumcordIcons.Plus,
                modifier = Modifier.fillMaxWidth().testTag(OWN_WORDS_IMPORT_CONFIRM_TEST_TAG),
            )
            MumcordButton(
                text = stringResource(R.string.action_cancel),
                onClick = actions::cancelImportStandardWords,
                style = MumcordButtonStyle.Secondary,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}
