// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.FileCard
import app.mumcord.mobile.bridge.FileCardState
import app.mumcord.mobile.bridge.FileDownloadBlock
import app.mumcord.mobile.bridge.OwnShare
import app.mumcord.mobile.bridge.BlockedPerson
import app.mumcord.mobile.bridge.Channel
import app.mumcord.mobile.bridge.ChannelPermissions
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.ContentBlock
import app.mumcord.mobile.bridge.EditOffer
import app.mumcord.mobile.bridge.PendingChange
import app.mumcord.mobile.bridge.Conversation
import app.mumcord.mobile.bridge.MessageContent
import app.mumcord.mobile.bridge.MessageRequest
import app.mumcord.mobile.bridge.PublicServer
import app.mumcord.mobile.bridge.Reaction
import app.mumcord.mobile.bridge.Reactor
import app.mumcord.mobile.bridge.ReplyQuote
import app.mumcord.mobile.bridge.Person
import app.mumcord.mobile.bridge.PersonBot
import app.mumcord.mobile.bridge.SavedServer
import app.mumcord.mobile.bridge.ServerState
import app.mumcord.mobile.bridge.Span

// Builders with defaults, so a new field in the bridge types does not touch every test.

fun channel(
    id: UInt,
    name: String,
    parentId: UInt? = null,
    position: Int = 0,
) = Channel(
    id = id,
    parentId = parentId,
    name = name,
    position = position,
    hasDescription = false,
    maxPeople = null,
    temporary = false,
    restricted = false,
    canEnter = true,
    permissions = ChannelPermissions(
        speak = false,
        whisper = false,
        textMessage = false,
        movePeople = false,
        muteDeafen = false,
        kick = false,
        ban = false,
    ),
)

fun person(
    session: UInt,
    name: String,
    channelId: UInt = 0u,
    isSelf: Boolean = false,
    blocked: Boolean = false,
    supportsChatRequests: Boolean = false,
    bot: PersonBot? = null,
    usesMumcord: Boolean = false,
) = Person(
    session = session,
    channelId = channelId,
    name = name,
    isSelf = isSelf,
    talking = false,
    selfMuted = false,
    selfDeafened = false,
    serverMuted = false,
    serverDeafened = false,
    suppressed = false,
    localVolume = 100u,
    locallyMuted = false,
    streaming = false,
    camera = false,
    blocked = blocked,
    supportsChatRequests = supportsChatRequests,
    bot = bot,
    usesMumcord = usesMumcord,
)

fun serverState(
    selfSession: UInt,
    channels: List<Channel>,
    people: List<Person>,
) = ServerState(selfSession = selfSession, channels = channels, people = people)

fun savedServer(
    id: Long,
    name: String,
    address: String = "${name.lowercase().replace(" ", "")}.example",
    port: UShort = 64738u,
    username: String = "Me",
    hasPassword: Boolean = false,
) = SavedServer(
    id = id,
    name = name,
    address = address,
    port = port,
    username = username,
    hasPassword = hasPassword,
    identityId = null,
)

fun publicServer(name: String, host: String, country: String = "Germany", code: String = "DE", port: UShort = 64738u) =
    PublicServer(name = name, host = host, port = port, country = country, countryCode = code)

fun span(text: String) = Span(
    text = text,
    bold = false,
    italic = false,
    underline = false,
    strikethrough = false,
    code = false,
    link = null,
    mention = false,
)

fun messageContent(
    text: String = "Hello",
    blocks: List<ContentBlock> = listOf(ContentBlock.Paragraph(listOf(span(text)))),
) = MessageContent(reply = null, blocks = blocks, truncated = false)

fun chatMessage(
    id: String = "m1",
    chat: ChatId = ChatId.Channel(0u),
    senderName: String = "Alice",
    senderSession: UInt? = null,
    own: Boolean = false,
    sentAtMs: Long = 0,
    content: MessageContent = messageContent(),
    edit: EditOffer = EditOffer.NotOffered,
    editedAtMs: Long? = null,
    deleted: Boolean = false,
    pendingChange: PendingChange? = null,
    quoteKeys: List<String> = emptyList(),
    replyKey: String? = null,
    dismissedPreviews: List<String> = emptyList(),
    file: FileCard? = null,
    reactions: List<Reaction> = emptyList(),
    canReact: Boolean = !deleted,
) = ChatMessage(
    id = id,
    chat = chat,
    senderName = senderName,
    senderSession = senderSession,
    senderCertHash = null,
    own = own,
    sentAtMs = sentAtMs,
    blocked = false,
    mentionsMe = false,
    content = content,
    quote = ReplyQuote(name = senderName, snippet = ""),
    edit = edit,
    editedAtMs = editedAtMs,
    deleted = deleted,
    pendingChange = pendingChange,
    quoteKeys = quoteKeys,
    replyKey = replyKey,
    dismissedPreviews = dismissedPreviews,
    file = file,
    reactions = reactions,
    canReact = canReact,
)

/** A reaction chip: [count] people, the user among them when [own]. */
fun reaction(emoji: String, count: Int = 1, own: Boolean = false, names: List<String> = List(count) { "Person ${it + 1}" }) =
    Reaction(
        emoji = emoji,
        count = count.toUInt(),
        own = own,
        reactors = names.mapIndexed { index, name -> Reactor(name, own && index == 0) },
        reporters = emptyList(),
    )

/** A shared file as a card shows it; by default one of somebody else that can be downloaded. */
fun fileCard(
    shareId: String = "0123456789abcdef0123456789abcdef",
    name: String = "holiday-clip.mp4",
    size: Long = 48_200_000,
    senderName: String = "Alice",
    own: Boolean = false,
    risky: Boolean = false,
    state: FileCardState = FileCardState.Available,
    downloadBlock: FileDownloadBlock? = null,
    share: OwnShare? = null,
    expiresAtMs: Long = 0,
) = FileCard(
    shareId = shareId,
    name = name,
    size = size.toULong(),
    mime = "video/mp4",
    sha256 = "3f9a2b7c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5dc21e",
    expiresAtMs = expiresAtMs,
    senderName = senderName,
    own = own,
    risky = risky,
    state = state,
    downloadBlock = downloadBlock ?: if (own) FileDownloadBlock.Own else null,
    share = share,
)

fun conversation(
    name: String,
    text: String,
    sentAtMs: Long = 0,
    peerSession: UInt? = null,
    unread: UInt = 0u,
    chat: ChatId = ChatId.Person("cert-${name.lowercase()}"),
) = Conversation(
    chat = chat,
    peerName = name,
    peerSession = peerSession,
    last = chatMessage("last-$name", chat, name, peerSession, sentAtMs = sentAtMs, content = messageContent(text)),
    unread = unread,
)

fun messageRequest(
    id: ULong,
    name: String,
    session: UInt = 90u,
    note: String? = null,
    chatRequest: Boolean = note != null,
    messages: List<ChatMessage> = emptyList(),
) = MessageRequest(
    id = id,
    session = session,
    name = name,
    certHash = null,
    chatRequest = chatRequest,
    note = note,
    messages = messages,
    receivedAtMs = 0,
)

/** A block; [session] is the person on the server it covers right now, if they are there. */
fun blockedPerson(
    id: Long,
    name: String,
    serverLabel: String = "Nordlicht",
    session: UInt? = null,
) = BlockedPerson(
    id = id,
    name = name,
    serverLabel = serverLabel,
    blockedAtMs = 0,
    certHash = null,
    session = session,
)
