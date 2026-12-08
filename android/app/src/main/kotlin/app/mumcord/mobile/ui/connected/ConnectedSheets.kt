// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.R
import app.mumcord.mobile.ui.messages.ChatRequestOffer
import app.mumcord.mobile.ui.messages.MessagesController
import app.mumcord.mobile.ui.messages.MessagesUiState
import app.mumcord.mobile.ui.messages.PersonMessaging
import app.mumcord.mobile.bridge.WhisperTarget
import app.mumcord.mobile.design.components.MumcordIcon
import app.mumcord.mobile.design.components.MumcordButton
import app.mumcord.mobile.design.components.MumcordButtonStyle
import app.mumcord.mobile.design.components.MumcordList
import app.mumcord.mobile.design.components.MumcordListRow
import app.mumcord.mobile.design.components.MumcordPersonHeader
import app.mumcord.mobile.design.components.MumcordSliderRow
import app.mumcord.mobile.design.components.MumcordTextField
import app.mumcord.mobile.design.components.MumcordToggle
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.design.tokens.MumcordSize
import app.mumcord.mobile.ui.common.Paragraph
import app.mumcord.mobile.ui.common.SheetOverlay
import kotlin.math.roundToInt

const val CHANNEL_PASSWORD_JOIN_TEST_TAG = "channel-password-join"
const val CHANNEL_MENU_JOIN_TEST_TAG = "channel-menu-join"
const val CHANNEL_MENU_FOLD_TEST_TAG = "channel-menu-fold"
const val PERSON_MUTE_TEST_TAG = "person-mute"
const val PERSON_SHEET_TEST_TAG = "person-sheet"
const val PERSON_WHISPER_TEST_TAG = "person-whisper"
const val CHANNEL_MENU_SHOUT_TEST_TAG = "channel-menu-shout"
const val PERSON_MESSAGE_TEST_TAG = "person-message"
const val PERSON_CHAT_REQUEST_TEST_TAG = "person-chat-request"
const val PERSON_BLOCK_TEST_TAG = "person-block"
const val PERSON_CONNECTION_INFO_TEST_TAG = "person-connection-info"

/** Draws the sheet that is open over the connected screens. */
@Composable
fun ConnectedSheetHost(
    sheet: ConnectedSheet,
    actions: ConnectedController,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
    onMicrophoneContinue: () -> Unit,
    onMicrophoneNotNow: () -> Unit,
    onNotificationsContinue: () -> Unit = {},
    onNotificationsNotNow: () -> Unit = {},
    messages: MessagesUiState,
    messagesActions: MessagesController,
    onChannelAudio: (UInt) -> Unit = {},
) {
    when (sheet) {
        is ConnectedSheet.ChannelPassword -> ChannelPasswordSheet(sheet, actions, topInsets, bottomInsets)
        is ConnectedSheet.PersonSheet ->
            PersonSheet(sheet, messages.person(sheet.session), actions, messagesActions, topInsets, bottomInsets)
        is ConnectedSheet.ChannelMenu -> ChannelMenuSheet(sheet, actions, onChannelAudio, topInsets, bottomInsets)
        ConnectedSheet.Microphone -> MicrophoneSheet(onMicrophoneContinue, onMicrophoneNotNow, topInsets, bottomInsets)
        ConnectedSheet.Notifications ->
            NotificationSheet(onNotificationsContinue, onNotificationsNotNow, topInsets, bottomInsets)
        ConnectedSheet.OutputQuestion ->
            OutputQuestionSheet(actions::answerOutputQuestion, actions::dismissOutputQuestion, topInsets, bottomInsets)
        is ConnectedSheet.AudioOutput ->
            AudioOutputSheet(sheet.rows, actions::selectOutput, actions::dismissSheet, topInsets, bottomInsets)
        is ConnectedSheet.Moderation ->
            ModerationSheetHost(sheet.sheet, actions.moderation, actions::dismissSheet, topInsets, bottomInsets)
        is ConnectedSheet.ServerMenu -> ServerMenuSheet(sheet.serverName, actions, topInsets, bottomInsets)
        is ConnectedSheet.ServerInfoSheet -> ServerInfoSheet(sheet, actions, topInsets, bottomInsets)
        is ConnectedSheet.ConnectionInfo -> ConnectionInfoSheet(sheet, actions, topInsets, bottomInsets)
    }
}

@Composable
private fun ChannelPasswordSheet(
    sheet: ConnectedSheet.ChannelPassword,
    actions: ConnectedController,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    SheetOverlay(stringResource(R.string.channel_password_title), actions::dismissSheet, topInsets, bottomInsets) {
        Paragraph(stringResource(R.string.channel_password_text, sheet.channelName))
        MumcordTextField(
            value = sheet.password,
            onValueChange = actions::changePassword,
            label = stringResource(R.string.password_label),
            error = if (sheet.wrong) stringResource(R.string.channel_password_wrong) else null,
            password = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go),
            keyboardActions = KeyboardActions(onGo = { actions.submitPassword() }),
        )
        MumcordButton(
            text = stringResource(R.string.channel_join),
            onClick = actions::submitPassword,
            enabled = sheet.password.isNotEmpty(),
            modifier = Modifier.fillMaxWidth().testTag(CHANNEL_PASSWORD_JOIN_TEST_TAG),
        )
        MumcordButton(
            text = stringResource(R.string.action_cancel),
            onClick = actions::dismissSheet,
            style = MumcordButtonStyle.Secondary,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

/**
 * Mockup `06-person-sheet`: the head, the two settings that apply to the user only, private
 * message and whisper, and the moderation entries the server allows. The card with the chat
 * request and blocking has no mockup; it sits between whisper and moderation. "Connection info"
 * (FR-5.134, no mockup) ends the card with private message and whisper, as the desktop lists it
 * among the person's own entries.
 */
@Composable
private fun PersonSheet(
    sheet: ConnectedSheet.PersonSheet,
    messaging: PersonMessaging,
    actions: ConnectedController,
    messagesActions: MessagesController,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    SheetOverlay(title = null, actions::dismissSheet, topInsets, bottomInsets, paneTitle = sheet.name) {
        MumcordPersonHeader(
            name = sheet.name,
            initials = sheet.name.initials(1),
            colorSlot = avatarSlot(sheet.name),
            channelName = sheet.channelName,
            status = sheet.state.statusIcons(),
            badge = sheet.badge.slot(),
            detail = sheet.bot?.let { (listOf(it.software) + botModuleNames(it.modules)).joinToString(BOT_LINE_SEPARATOR) },
            modifier = Modifier.testTag(PERSON_SHEET_TEST_TAG),
        )
        MumcordList(horizontalMargin = 0.dp, background = MumcordTheme.colors.bgHover) {
            MumcordSliderRow(
                title = stringResource(R.string.person_volume),
                valueText = stringResource(R.string.person_volume_value, sheet.volumePercent),
                value = sheet.volumePercent / ConnectedController.MAX_VOLUME_PERCENT.toFloat(),
                onValueChange = { actions.changeVolume((it * ConnectedController.MAX_VOLUME_PERCENT).roundToInt()) },
                icon = MumcordIcons.Volume,
            )
            MumcordListRow(
                title = stringResource(R.string.person_mute),
                icon = MumcordIcons.VolumeX,
                divider = true,
                trailing = {
                    MumcordToggle(
                        checked = sheet.locallyMuted,
                        onCheckedChange = actions::setLocalMute,
                        contentDescription = stringResource(R.string.person_mute),
                        modifier = Modifier.testTag(PERSON_MUTE_TEST_TAG),
                    )
                },
            )
        }
        MumcordList(horizontalMargin = 0.dp, background = MumcordTheme.colors.bgHover) {
            MumcordListRow(
                title = stringResource(R.string.person_message),
                icon = MumcordIcons.Message,
                trailing = { SheetChevron() },
                onClick = { messagesActions.messagePerson(sheet.session) },
                modifier = Modifier.testTag(PERSON_MESSAGE_TEST_TAG),
            )
            MumcordListRow(
                title = stringResource(R.string.person_whisper, sheet.name),
                icon = MumcordIcons.Users,
                divider = true,
                trailing = { SheetChevron() },
                onClick = { actions.openWhisper(WhisperTarget.Person(sheet.session)) },
                modifier = Modifier.testTag(PERSON_WHISPER_TEST_TAG),
            )
            MumcordListRow(
                title = stringResource(R.string.connection_info_title),
                icon = MumcordIcons.Activity,
                divider = true,
                trailing = { SheetChevron() },
                onClick = actions::openConnectionInfo,
                modifier = Modifier.testTag(PERSON_CONNECTION_INFO_TEST_TAG),
            )
        }
        MumcordList(horizontalMargin = 0.dp, background = MumcordTheme.colors.bgHover) {
            when (messaging.chatRequest) {
                ChatRequestOffer.Offer -> MumcordListRow(
                    title = stringResource(R.string.person_chat_request),
                    icon = MumcordIcons.Send,
                    trailing = { SheetChevron() },
                    onClick = { messagesActions.askChatRequest(sheet.session) },
                    modifier = Modifier.testTag(PERSON_CHAT_REQUEST_TEST_TAG),
                )
                // A decline is never told, so there is nothing to tap while it is on its way.
                ChatRequestOffer.Pending -> MumcordListRow(
                    title = stringResource(R.string.person_chat_request_pending),
                    icon = MumcordIcons.Send,
                    modifier = Modifier.testTag(PERSON_CHAT_REQUEST_TEST_TAG),
                )
                ChatRequestOffer.Accepted, ChatRequestOffer.Unsupported -> Unit
            }
            val blocked = messaging.blocked
            MumcordListRow(
                title = stringResource(if (blocked) R.string.person_unblock else R.string.person_block),
                icon = MumcordIcons.Shield,
                danger = !blocked,
                divider = messaging.chatRequest.shown,
                onClick = {
                    if (blocked) messagesActions.unblockPerson(sheet.session) else messagesActions.askBlock(sheet.session)
                },
                modifier = Modifier.testTag(PERSON_BLOCK_TEST_TAG),
            )
        }
        ModerationSection(sheet.moderation, actions.moderation)
    }
}

@Composable
private fun SheetChevron() {
    MumcordIcon(
        MumcordIcons.ChevronRight,
        contentDescription = null,
        tint = MumcordTheme.colors.textMuted,
        size = MumcordSize.iconSm,
    )
}

/**
 * What a long press on a channel offers: joining and folding, which are also on the row, shouting,
 * and the channel's audio profile (mobile issue #48).
 */
@Composable
private fun ChannelMenuSheet(
    sheet: ConnectedSheet.ChannelMenu,
    actions: ConnectedController,
    onChannelAudio: (UInt) -> Unit,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    SheetOverlay(sheet.name, actions::dismissSheet, topInsets, bottomInsets) {
        MumcordList(horizontalMargin = 0.dp, background = MumcordTheme.colors.bgHover) {
            if (sheet.canJoin) {
                MumcordListRow(
                    title = stringResource(R.string.channel_join),
                    icon = MumcordIcons.Volume,
                    onClick = { actions.join(sheet.id) },
                    modifier = Modifier.testTag(CHANNEL_MENU_JOIN_TEST_TAG),
                )
            }
            if (sheet.expanded != null) {
                MumcordListRow(
                    title = stringResource(if (sheet.expanded) R.string.channel_collapse else R.string.channel_expand),
                    icon = if (sheet.expanded) MumcordIcons.ChevronUp else MumcordIcons.ChevronDown,
                    divider = sheet.canJoin,
                    onClick = { actions.toggleCollapsed(sheet.id) },
                    modifier = Modifier.testTag(CHANNEL_MENU_FOLD_TEST_TAG),
                )
            }
            MumcordListRow(
                title = stringResource(R.string.channel_shout),
                icon = MumcordIcons.Users,
                divider = sheet.canJoin || sheet.expanded != null,
                onClick = { actions.openWhisper(WhisperTarget.Channel(sheet.id)) },
                modifier = Modifier.testTag(CHANNEL_MENU_SHOUT_TEST_TAG),
            )
            MumcordListRow(
                title = stringResource(R.string.channel_audio_open),
                icon = MumcordIcons.Headphones,
                divider = true,
                onClick = {
                    actions.dismissSheet()
                    onChannelAudio(sheet.id)
                },
                modifier = Modifier.testTag(CHANNEL_MENU_AUDIO_TEST_TAG),
            )
        }
    }
}
