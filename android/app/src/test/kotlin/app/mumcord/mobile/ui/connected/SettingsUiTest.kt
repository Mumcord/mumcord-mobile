// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.ActivityEntry
import app.mumcord.mobile.bridge.ActivityKind
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ContentFilterSettings
import app.mumcord.mobile.bridge.DefaultOutput
import app.mumcord.mobile.bridge.DirectConnections
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.TalkMode
import app.mumcord.mobile.session.AppLanguages
import app.mumcord.mobile.session.FAKE_MOBILE_SETTINGS
import app.mumcord.mobile.session.InMemoryMessageNotificationSettings
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.FakeIdleNotifier
import app.mumcord.mobile.session.IdleDisconnect
import app.mumcord.mobile.session.IdleTimes
import app.mumcord.mobile.session.MOCKUP_GAMING
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.currentEmojiLanguage
import app.mumcord.mobile.session.mockupVoiceServer
import app.mumcord.mobile.session.savedServer
import app.mumcord.mobile.ui.AppViewModel
import app.mumcord.mobile.ui.Overlay
import app.mumcord.mobile.ui.connect.FakeLocalNetworkGateway
import app.mumcord.mobile.ui.setup.SetupStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The More tab (activity badge, settings) and the notice after "disconnect when alone", through the view model. */
@OptIn(ExperimentalCoroutinesApi::class)
class SettingsUiTest {
    private val dispatcher = StandardTestDispatcher()
    private lateinit var engine: FakeEngine
    private val notifier = FakeIdleNotifier()
    private val messageSettings = InMemoryMessageNotificationSettings()

    private object DoneSetup : SetupStore {
        override val firstStartDone = true
        override fun markFirstStartDone() = Unit
    }

    @Before
    fun setUp() = Dispatchers.setMain(dispatcher)

    @After
    fun tearDown() = Dispatchers.resetMain()

    /** Connected to Nordlicht, alone in the Lobby; "disconnect when alone" waits 20 s and warns for 10 s. */
    private suspend fun TestScope.connected(languages: AppLanguages = AppLanguages.PhoneOnly): AppViewModel {
        val server = mockupVoiceServer().let { all ->
            all.copy(people = all.people.map { if (it.isSelf) it else it.copy(channelId = MOCKUP_GAMING) })
        }
        val repository = SessionRepository(
            engineFactory = { listener ->
                FakeEngine(listener, server, servers = listOf(savedServer(1, "Nordlicht"))).also { engine = it }
            },
            scope = backgroundScope,
            engineDispatcher = dispatcher,
            log = {},
        )
        repository.loadServers()
        val idle = IdleDisconnect(repository, notifier, backgroundScope, clock = { currentTime }) { IdleTimes(20_000, 10_000) }
        val viewModel = AppViewModel(
            repository,
            DoneSetup,
            FakeLocalNetworkGateway(),
            FakeMicrophoneAccess(),
            messageSettings = messageSettings,
            idle = idle,
            languages = languages,
        )
        backgroundScope.launch { viewModel.uiState.collect() }
        backgroundScope.launch { viewModel.moreState.collect() }
        runCurrent()
        viewModel.connect(1)
        runCurrent()
        return viewModel
    }

    private val AppViewModel.settings get() = moreState.value?.settings

    private val AppViewModel.badge get() = moreState.value!!.activityBadge

    private fun activity(id: Int, self: Boolean = false) = BridgeEvent.ActivityAdded(
        ActivityEntry(
            id = id.toULong(),
            kind = if (self) ActivityKind.MOVED else ActivityKind.JOINED,
            session = id.toUInt(),
            name = "Person $id",
            isSelf = self,
            channelId = MOCKUP_GAMING,
            channelName = "Gaming",
            atMs = id.toLong(),
        ),
    )

    @Test
    fun theSettingsOpenFromMoreWithTheDefaultsOfTheSpecification() = runTest(dispatcher) {
        val viewModel = connected()
        assertNull("Closed at first", viewModel.settings)

        viewModel.connected.selectTab(ConnectedTab.More)
        viewModel.more.openSettings()
        // What the app does while the settings are on screen.
        backgroundScope.launch { viewModel.voiceQuality.watch() }
        runCurrent()

        val settings = viewModel.settings!!
        assertFalse("Start streams automatically", settings.mobile.mobileDataAutoplayStreams)
        assertTrue("Load images and GIFs", settings.mobile.mobileDataLoadMedia)
        assertFalse("Reduced voice quality", settings.mobile.mobileDataReducedVoice)
        assertFalse("Disconnect when alone", settings.mobile.idleDisconnect)
        assertTrue("Private messages", settings.app.notifyPrivateMessages)
        assertTrue("Mentions", settings.app.notifyMentions)
        assertFalse("Show sender only", settings.senderOnly)
        assertNull("History is kept", settings.app.historyMaxAgeDays)
        assertEquals(TalkMode.VOICE_ACTIVITY, settings.talkMode)
        assertEquals("Read from the engine", NoiseSuppression.STANDARD, settings.voiceQuality?.noiseSuppression)
        assertFalse("This phone has no earpiece", settings.hasEarpiece)

        viewModel.more.back()
        runCurrent()
        assertNull(viewModel.settings)
    }

    @Test
    fun everySwitchIsSavedAtOnceAndLeavesTheOthersAlone() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()

        viewModel.more.changeMobile { it.copy(mobileDataAutoplayStreams = true) }
        viewModel.more.changeMobile { it.copy(mobileDataLoadMedia = false) }
        viewModel.more.changeMobile { it.copy(mobileDataReducedVoice = true) }
        viewModel.more.changeMobile { it.copy(idleDisconnect = true) }
        viewModel.more.changeApp { it.copy(notifyPrivateMessages = false) }
        viewModel.more.changeApp { it.copy(notifyMentions = false) }
        viewModel.more.selectNoiseSuppression(NoiseSuppression.ADVANCED)
        viewModel.more.setSenderOnly(true)
        runCurrent()

        val expected = FAKE_MOBILE_SETTINGS.copy(
            mobileDataAutoplayStreams = true,
            mobileDataLoadMedia = false,
            mobileDataReducedVoice = true,
            idleDisconnect = true,
        )
        assertEquals(expected, engine.mobileSettings)
        assertFalse(engine.appSettings.notifyPrivateMessages)
        assertFalse(engine.appSettings.notifyMentions)
        assertTrue("The other shared settings stay", engine.appSettings.linkPreviews)
        assertEquals(NoiseSuppression.ADVANCED, engine.noiseSuppression)
        assertTrue(messageSettings.senderOnly.value)
        val shown = viewModel.settings!!
        assertEquals("The screen shows what was saved", expected, shown.mobile)
        assertEquals(engine.appSettings, shown.app)
        assertEquals(NoiseSuppression.ADVANCED, shown.voiceQuality?.noiseSuppression)
        assertTrue(shown.senderOnly)
    }

    @Test
    fun directConnectionsStartUndecidedAndEitherPositionIsADecision() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        runCurrent()
        assertEquals("Undecided, as on the desktop", DirectConnections.ASK, viewModel.settings!!.app.directConnections)
        assertFalse("The switch is off until the user says yes", viewModel.settings!!.directConnectionsAllowed)

        viewModel.more.setDirectConnections(true)
        runCurrent()
        assertEquals(DirectConnections.ALLOWED, engine.appSettings.directConnections)
        assertTrue(viewModel.settings!!.directConnectionsAllowed)

        viewModel.more.setDirectConnections(false)
        runCurrent()
        assertEquals(DirectConnections.REFUSED, engine.appSettings.directConnections)
        assertFalse(viewModel.settings!!.directConnectionsAllowed)
        assertTrue("The other shared settings stay", engine.appSettings.notifyMentions)
    }

    @Test
    fun theAnswerToTheQuestionShowsInTheSettings() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        viewModel.streams.answerDirectConnections(true)
        runCurrent()
        assertTrue(viewModel.settings!!.directConnectionsAllowed)
    }

    @Test
    fun aChoiceFromASheetIsSavedAndClosesIt() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()

        viewModel.more.openSheet(SettingsSheet.TalkMode)
        runCurrent()
        assertEquals(SettingsSheet.TalkMode, viewModel.settings!!.sheet)
        viewModel.more.selectTalkMode(TalkMode.PUSH_TO_TALK)
        runCurrent()
        assertNull(viewModel.settings!!.sheet)
        assertEquals(TalkMode.PUSH_TO_TALK, engine.talkMode)
        assertEquals(TalkMode.PUSH_TO_TALK, viewModel.settings!!.talkMode)

        viewModel.more.openSheet(SettingsSheet.TalkMode)
        viewModel.more.selectTalkMode(TalkMode.CONTINUOUS)
        runCurrent()
        assertNull(viewModel.settings!!.sheet)
        assertEquals(TalkMode.CONTINUOUS, engine.talkMode)
        assertEquals(TalkMode.CONTINUOUS, viewModel.settings!!.talkMode)

        viewModel.more.openSheet(SettingsSheet.HistoryAge)
        viewModel.more.selectHistoryAge(30u)
        runCurrent()
        assertEquals(30u, engine.appSettings.historyMaxAgeDays)
        assertEquals(30u, viewModel.settings!!.app.historyMaxAgeDays)

        viewModel.more.openSheet(SettingsSheet.PreviewCache)
        viewModel.more.selectPreviewCacheDays(null)
        runCurrent()
        assertNull(engine.appSettings.previewCacheDays)
        assertNull(viewModel.settings!!.sheet)

        viewModel.more.openSheet(SettingsSheet.DefaultOutput)
        viewModel.more.selectDefaultOutput(DefaultOutput.EARPIECE)
        runCurrent()
        assertEquals(DefaultOutput.EARPIECE, engine.mobileSettings.defaultOutput)
        assertNull(viewModel.settings!!.sheet)
    }

    @Test
    fun theHistoryChoicesAreTheDesktops() {
        assertEquals(listOf(null, 7u, 30u, 90u, 365u), HISTORY_AGE_DAYS)
    }

    @Test
    fun theActivityBadgeCountsWhatOthersDidUntilTheLogIsOpened() = runTest(dispatcher) {
        val viewModel = connected()
        assertEquals(0, viewModel.badge)

        engine.emit(activity(1))
        engine.emit(activity(2))
        engine.emit(activity(3, self = true))
        runCurrent()
        assertEquals("the user's own move is not news", 2, viewModel.badge)
        assertEquals(listOf(3uL, 2uL, 1uL), viewModel.moreState.value!!.activity.map { it.id })

        viewModel.more.openActivity()
        engine.emit(activity(4))
        runCurrent()
        assertEquals(MorePage.Activity, viewModel.moreState.value!!.page)
        assertEquals(0, viewModel.badge)

        viewModel.more.back()
        runCurrent()
        assertEquals("seen while the log was open", 0, viewModel.badge)

        engine.emit(activity(5))
        runCurrent()
        assertEquals(1, viewModel.badge)

        viewModel.more.selectFilter(ActivityFilter.Streams)
        viewModel.disconnect()
        runCurrent()
        assertEquals(MoreLocal(), viewModel.more.local.value)
    }

    @Test
    fun afterDisconnectingAloneTheAppSaysSoAndOffersToReconnect() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.changeMobile { it.copy(idleDisconnect = true) }
        runCurrent()

        advanceTimeBy(30_000)
        runCurrent()

        assertNull("Back on the server list", viewModel.uiState.value.connected)
        assertEquals(Overlay.SessionEnded(1, "Nordlicht", alone = true), viewModel.uiState.value.overlay)
        assertTrue(notifier.disconnected)

        viewModel.reconnectAfterSessionEnded()
        runCurrent()
        assertNull(viewModel.uiState.value.overlay)
        assertFalse("The notification goes with the notice", notifier.disconnected)
        assertTrue(viewModel.uiState.value.connected != null)
    }

    @Test
    fun closingTheNoticeTakesTheNotificationAway() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.changeMobile { it.copy(idleDisconnect = true) }
        runCurrent()
        advanceTimeBy(30_000)
        runCurrent()

        viewModel.dismissOverlay()
        runCurrent()

        assertNull(viewModel.uiState.value.overlay)
        assertFalse(notifier.disconnected)
    }

    /** The phone's per-app language of Android 13 and later. */
    private class FakeAppLanguages(var system: String? = null) : AppLanguages {
        override val available = true

        override fun current(): String? = system

        override fun set(language: String?) {
            system = language
        }
    }

    @Test
    fun aChosenLanguageSwitchesTheAppAndIsSavedAsTheSharedSetting() = runTest(dispatcher) {
        val languages = FakeAppLanguages()
        val viewModel = connected(languages)
        viewModel.more.openSettings()
        runCurrent()
        assertTrue(viewModel.settings!!.languageChoice)

        viewModel.more.openSheet(SettingsSheet.Language)
        viewModel.more.selectLanguage("de")
        runCurrent()
        assertEquals("de", languages.system)
        assertEquals("de", engine.appSettings.language)
        assertEquals("de", viewModel.settings!!.app.language)
        assertNull(viewModel.settings!!.sheet)

        viewModel.more.selectLanguage(null)
        runCurrent()
        assertNull(languages.system)
        assertNull(engine.appSettings.language)
    }

    @Test
    fun aLanguageChosenInThePhonesSettingsBecomesTheSharedSetting() = runTest(dispatcher) {
        val languages = FakeAppLanguages(system = "fr")
        val viewModel = connected(languages)

        viewModel.more.syncLanguage()
        runCurrent()
        assertEquals("fr", engine.appSettings.language)
    }

    @Test
    fun withoutALanguagePerAppTheRowIsHiddenAndTheAppFollowsThePhone() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        viewModel.more.syncLanguage()
        runCurrent()
        assertFalse(viewModel.settings!!.languageChoice)
        assertNull(engine.appSettings.language)
    }

    @Test
    fun clearNowEmptiesThePreviewCacheAndSaysHowMuchItFreed() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        engine.previewCacheBytes = 2_048u
        viewModel.more.clearPreviewCache()
        runCurrent()
        assertEquals(2_048uL, viewModel.settings!!.previewCacheCleared)
        assertEquals(0uL, engine.previewCacheBytes)
    }

    // ----- content filter (FR-5.151, FR-5.152, AC-5.64) -----

    @Test
    fun hideOffensiveWordsIsOffAfterAFreshInstallAndSavedAtOnce() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        runCurrent()
        assertEquals(ContentFilterSettings(enabled = false, ownWords = emptyList()), viewModel.settings!!.contentFilter)
        assertEquals("The app names the language it shows", listOf(currentEmojiLanguage()), engine.contentFilterLanguages.distinct())

        viewModel.more.setHideOffensiveWords(true)
        runCurrent()
        assertTrue(engine.contentFilter.enabled)
        assertTrue(viewModel.settings!!.contentFilter.enabled)

        viewModel.more.setHideOffensiveWords(false)
        runCurrent()
        assertFalse(engine.contentFilter.enabled)
        assertFalse(viewModel.settings!!.contentFilter.enabled)
    }

    @Test
    fun importingTheStandardListAsksWithTheCountAndSkipsOwnWords() = runTest(dispatcher) {
        val viewModel = connected()
        engine.standardWords = listOf("darn", "Heck", "blast")
        engine.setContentFilter(ContentFilterSettings(enabled = true, ownWords = listOf("heck")))
        viewModel.more.openSettings()
        viewModel.more.openOwnWords()
        runCurrent()
        assertNull("Nothing asked yet", viewModel.moreState.value!!.ownWords!!.importCount)

        viewModel.more.requestImportStandardWords()
        runCurrent()
        assertEquals("The own word is skipped", 2, viewModel.moreState.value!!.ownWords!!.importCount)
        viewModel.more.cancelImportStandardWords()
        runCurrent()
        assertNull(viewModel.moreState.value!!.ownWords!!.importCount)
        assertEquals(listOf("heck"), engine.contentFilter.ownWords)

        viewModel.more.requestImportStandardWords()
        runCurrent()
        viewModel.more.confirmImportStandardWords()
        runCurrent()
        assertEquals(listOf("heck", "darn", "blast"), engine.contentFilter.ownWords)
        assertEquals(listOf("heck", "darn", "blast"), viewModel.moreState.value!!.ownWords!!.words)
        assertNull(viewModel.moreState.value!!.ownWords!!.importCount)

        // Asked again, there is nothing left to add.
        viewModel.more.requestImportStandardWords()
        runCurrent()
        assertEquals(0, viewModel.moreState.value!!.ownWords!!.importCount)
        viewModel.more.confirmImportStandardWords()
        runCurrent()
        assertEquals(listOf("heck", "darn", "blast"), engine.contentFilter.ownWords)
    }

    @Test
    fun ownWordsAreAddedRemovedAndAWordTheBridgeRefusesIsSaid() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        viewModel.more.openOwnWords()
        runCurrent()
        val empty = viewModel.moreState.value!!.ownWords!!
        assertTrue(empty.words.isEmpty())
        assertFalse("Nothing typed", empty.canAdd)

        viewModel.more.changeWordDraft("  Brokkoli ")
        runCurrent()
        assertTrue(viewModel.moreState.value!!.ownWords!!.canAdd)
        viewModel.more.addOwnWord()
        viewModel.more.changeWordDraft("Zonk")
        runCurrent()
        viewModel.more.addOwnWord()
        runCurrent()
        assertEquals(listOf("Brokkoli", "Zonk"), engine.contentFilter.ownWords)
        assertFalse("Added on their own, the filter stays off", engine.contentFilter.enabled)
        val listed = viewModel.moreState.value!!.ownWords!!
        assertEquals(listOf("Brokkoli", "Zonk"), listed.words)
        assertEquals("The field is empty again", "", listed.draft)

        viewModel.more.changeWordDraft("zonk")
        runCurrent()
        assertFalse("Already in the list", viewModel.moreState.value!!.ownWords!!.canAdd)

        viewModel.more.changeWordDraft("!!!")
        viewModel.more.addOwnWord()
        runCurrent()
        assertTrue(viewModel.moreState.value!!.ownWords!!.refused)
        assertEquals("!!!", viewModel.moreState.value!!.ownWords!!.draft)
        viewModel.more.changeWordDraft("!!")
        runCurrent()
        assertFalse("Typing again clears the error", viewModel.moreState.value!!.ownWords!!.refused)

        viewModel.more.removeOwnWord("Brokkoli")
        runCurrent()
        assertEquals(listOf("Zonk"), engine.contentFilter.ownWords)

        viewModel.more.back()
        runCurrent()
        assertEquals("Back to the settings", MorePage.Settings, viewModel.moreState.value!!.page)
        assertEquals(listOf("Zonk"), viewModel.settings!!.contentFilter.ownWords)
    }
}
