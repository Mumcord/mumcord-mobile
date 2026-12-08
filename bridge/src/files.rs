// SPDX-License-Identifier: AGPL-3.0-only

//! File sharing in channels (mobile spec FR-5.110 … FR-5.114, decision D-10): the desktop's
//! file sharing (Mumcord spec 07) as the phone uses it.
//!
//! The rules, the offer message, the relay-only transfer, the checksum and the queue are the
//! engine's; the bridge adds what is different on a phone:
//!
//! - **Copies of shared files.** Phone pickers lend a file only for a short time, so the app
//!   copies each picked file to a path from [`MumcordEngine::file_copy_target`] and adds that
//!   copy as a chip. The copy belongs to the bridge: it is deleted when its chip is removed,
//!   when its share ends (Stop sharing, 24 hours, disconnecting) and, for anything a killed app
//!   left behind, when the next engine starts.
//! - **Downloads stay in the app's own storage** (`<data dir>/downloads/Mumcord/`), where only
//!   the app can read them, until the user saves them somewhere with the system's dialogs. They
//!   go with their message by the history retention setting (FR-5.53): a download older than
//!   the retention period is deleted, as its message is older still.
//!
//! Card and chip states arrive as [`BridgeEvent::FileCardChanged`](crate::BridgeEvent::FileCardChanged)
//! and [`BridgeEvent::FileChipChanged`](crate::BridgeEvent::FileChipChanged). Names in cards are
//! untrusted: the engine sanitises file names (FR-7.23), the bridge cleans the people's names.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};

use mumcord_engine::files::card::{
    CardState, DownloadBlock, FailReason, FileCardView, FilesUnavailable, OwnShareView, Unavailable,
};
use mumcord_engine::files::sender::{ChipError, ChipState, ChipView};
use mumcord_engine::files::share::EndReason;
use mumcord_engine::peer::RelayUnavailable;
use mumcord_engine::store::P2pMode;
use mumcord_engine::{Engine, EngineEvent};

use crate::chat::{ChatId, ChatMessage, clean_name};
use crate::engine::{MumcordEngine, connected_server};
use crate::error::BridgeError;
use crate::events::lock;

/// Largest file that can be shared: 2 GiB (FR-7.12).
pub const MAX_FILE_SIZE: u64 = mumcord_engine::files::MAX_FILE_SIZE;

/// Folder of the copies of shared files, inside the engine's data folder.
const COPIES_DIR: &str = "mobile-shares";
/// Folder the downloads are saved in, inside the engine's data folder. The engine adds
/// `Mumcord/` (its default save folder inside "Downloads").
const DOWNLOADS_DIR: &str = "downloads";
/// Longest name of a copy, in bytes; the engine cuts displayed names to 200 characters anyway.
const MAX_COPY_NAME: usize = 200;

/// Why file sharing is not available on the connected server, in the desktop's order (FR-7.9).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FileSharingUnavailable {
    /// "This server has no relay, so file sharing isn't available"
    NoRelay,
    /// "This server's relay doesn't allow file sharing"
    RelayNoFiles,
    /// "File sharing needs a client certificate"
    NoCertificate,
    /// "File sharing needs the relay; your peer-to-peer setting is Off"
    PeerToPeerOff,
    /// "File sharing needs the relay; your peer-to-peer setting is Direct only"
    PeerToPeerDirectOnly,
}

/// Why a card's "Download" is disabled (FR-7.21); shown as its reason.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FileDownloadBlock {
    /// The user's own offer: no Download at all.
    Own,
    Unavailable {
        reason: FileSharingUnavailable,
    },
    /// "You turned off receiving files"
    ReceiveOff,
    /// "Larger than your limit of {limit}"
    TooLarge {
        limit_bytes: u64,
    },
    /// "Another download is running": one download at a time.
    AnotherDownload,
}

/// Why a card cannot be downloaded right now (FR-7.20).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FileUnavailableReason {
    /// "{sender} is offline"
    SenderOffline,
    /// "Sharing ended"
    Ended,
    /// "Expired"
    Expired,
}

/// What went wrong with a relay connection, in the few cases the phone words differently.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FileRelayProblem {
    /// The relay could not be reached or did not answer.
    NotReachable,
    /// The relay only serves registered users.
    RegisteredOnly,
    /// The relay is full or asked to wait.
    Busy,
    /// The other person cannot use the relay.
    PeerCannotRelay,
    /// Any other refusal.
    Refused,
}

/// Why a download failed: "Download failed: {reason}" (FR-7.20, FR-7.34).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FileFailure {
    /// "{sender} did not answer"
    NoAnswer,
    /// "{sender} is busy, try again later"
    Busy,
    /// "Couldn't connect through the relay: {reason}"
    RelayConnect { problem: Option<FileRelayProblem> },
    /// "The transfer stalled"
    Stalled,
    /// The connection dropped during the transfer.
    ConnectionLost,
    /// "Not enough space on this phone"
    NoSpace,
    /// Writing the file failed; `detail` is the system's text.
    WriteFailed { detail: String },
}

/// A card's state as the recipient sees it (Mumcord spec 07, section 7.2).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FileCardState {
    Available,
    Unavailable {
        reason: FileUnavailableReason,
    },
    /// The request is on its way; waiting for the sender's answer.
    Requested,
    /// "Queued (position {n})"; 1 is next.
    Queued {
        position: u32,
    },
    Downloading {
        received: u64,
        bytes_per_sec: u64,
    },
    /// All bytes arrived; the checksum is compared.
    Checking,
    /// "Downloaded and checked": "Open" and "Save" work.
    Done,
    /// "The file changed in transit or doesn't match the offer – deleted"
    Mismatch,
    Failed {
        reason: FileFailure,
    },
    Cancelled,
}

/// Why an own share ended (FR-7.15).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ShareEndReason {
    Expired,
    Stopped,
    /// The user left the server.
    LeftServer,
    /// The app was closed.
    Quit,
    /// "The file changed on disk, so sharing stopped"
    FileChanged,
}

/// The sender's view of an own share (FR-7.16).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OwnShare {
    /// The share still serves downloads; false shows "Sharing ended".
    pub active: bool,
    /// Why it ended; none for a share of an earlier run of the app.
    pub end_reason: Option<ShareEndReason>,
    /// Who finished a download, in order. Untrusted names, cleaned.
    pub downloaded_by: Vec<String>,
    /// The person the file is being sent to now.
    pub sending_to: Option<String>,
    /// Percent of the running transfer.
    pub sending_percent: u8,
    /// "{n} waiting"
    pub waiting: u32,
}

/// A shared file in the channel chat.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FileCard {
    pub share_id: String,
    /// Sanitised file name (FR-7.23).
    pub name: String,
    pub size: u64,
    /// The type the sender named; display only, untrusted.
    pub mime: String,
    /// Full SHA-256, 64 lowercase hex characters.
    pub sha256: String,
    pub expires_at_ms: i64,
    pub sender_name: String,
    pub own: bool,
    /// A program or script (FR-7.24): the warning replaces the confirmation.
    pub risky: bool,
    pub state: FileCardState,
    pub download_block: Option<FileDownloadBlock>,
    /// Own cards only.
    pub share: Option<OwnShare>,
}

/// Why a chosen file cannot be shared.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FileChipError {
    /// "{name} is larger than 2 GB and can't be shared"
    TooLarge,
    /// "Couldn't read {name}"
    Unreadable,
    /// "The server refused the message: {detail}"; the server's own text.
    ServerRefused {
        detail: String,
    },
    Other {
        detail: String,
    },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FileChipState {
    Ready,
    /// "Checking… {percent} %" while the checksum is computed on send (FR-7.14).
    Checking {
        done: u64,
        total: u64,
    },
    Failed {
        error: FileChipError,
    },
    /// The offer was posted; the chip leaves the message field.
    Sent,
}

/// A chosen file in the message field.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FileChip {
    pub id: u64,
    pub name: String,
    pub size: Option<u64>,
    pub state: FileChipState,
}

fn unavailable(reason: FilesUnavailable) -> FileSharingUnavailable {
    match reason {
        FilesUnavailable::NoRelay => FileSharingUnavailable::NoRelay,
        FilesUnavailable::RelayNoFiles => FileSharingUnavailable::RelayNoFiles,
        FilesUnavailable::NoCertificate => FileSharingUnavailable::NoCertificate,
        FilesUnavailable::P2pMode(P2pMode::DirectOnly) => {
            FileSharingUnavailable::PeerToPeerDirectOnly
        }
        FilesUnavailable::P2pMode(_) => FileSharingUnavailable::PeerToPeerOff,
    }
}

fn download_block(block: DownloadBlock) -> FileDownloadBlock {
    match block {
        DownloadBlock::Own => FileDownloadBlock::Own,
        DownloadBlock::Unavailable(reason) => FileDownloadBlock::Unavailable {
            reason: unavailable(reason),
        },
        DownloadBlock::ReceiveOff => FileDownloadBlock::ReceiveOff,
        DownloadBlock::TooLarge(limit) => FileDownloadBlock::TooLarge {
            limit_bytes: limit.bytes(),
        },
        DownloadBlock::AnotherDownload => FileDownloadBlock::AnotherDownload,
    }
}

fn relay_problem(reason: &RelayUnavailable) -> FileRelayProblem {
    match reason {
        RelayUnavailable::NotRegistered | RelayUnavailable::GroupNotAllowed => {
            FileRelayProblem::RegisteredOnly
        }
        RelayUnavailable::RelayFull | RelayUnavailable::RateLimited => FileRelayProblem::Busy,
        RelayUnavailable::PeerCannotRelay | RelayUnavailable::PeerGone => {
            FileRelayProblem::PeerCannotRelay
        }
        RelayUnavailable::Refused(_)
        | RelayUnavailable::Denied
        | RelayUnavailable::UseNotAllowed(_)
        | RelayUnavailable::Untrusted
        | RelayUnavailable::Conflict => FileRelayProblem::Refused,
        _ => FileRelayProblem::NotReachable,
    }
}

fn failure(reason: &FailReason) -> FileFailure {
    match reason {
        FailReason::NoAnswer => FileFailure::NoAnswer,
        FailReason::Busy => FileFailure::Busy,
        FailReason::Connect(reason) => FileFailure::RelayConnect {
            problem: reason.as_ref().map(relay_problem),
        },
        FailReason::Stalled => FileFailure::Stalled,
        FailReason::ConnectionLost => FileFailure::ConnectionLost,
        // The folder is the app's own and means nothing to the user.
        FailReason::NoSpace(_) => FileFailure::NoSpace,
        FailReason::Io(detail) => FileFailure::WriteFailed {
            detail: detail.clone(),
        },
    }
}

fn card_state(state: &CardState) -> FileCardState {
    match state {
        CardState::Available => FileCardState::Available,
        CardState::Unavailable(reason) => FileCardState::Unavailable {
            reason: match reason {
                Unavailable::SenderOffline => FileUnavailableReason::SenderOffline,
                Unavailable::Ended => FileUnavailableReason::Ended,
                Unavailable::Expired => FileUnavailableReason::Expired,
            },
        },
        CardState::Requested => FileCardState::Requested,
        CardState::Queued { position } => FileCardState::Queued {
            position: u32::from(*position),
        },
        CardState::Downloading {
            received,
            bytes_per_sec,
        } => FileCardState::Downloading {
            received: *received,
            bytes_per_sec: *bytes_per_sec,
        },
        CardState::Checking => FileCardState::Checking,
        CardState::Done { .. } => FileCardState::Done,
        CardState::Mismatch => FileCardState::Mismatch,
        CardState::Failed(reason) => FileCardState::Failed {
            reason: failure(reason),
        },
        CardState::Cancelled => FileCardState::Cancelled,
    }
}

fn end_reason(reason: EndReason) -> ShareEndReason {
    match reason {
        EndReason::Expired => ShareEndReason::Expired,
        EndReason::Stopped => ShareEndReason::Stopped,
        EndReason::LeftServer => ShareEndReason::LeftServer,
        EndReason::Quit => ShareEndReason::Quit,
        EndReason::FileChanged => ShareEndReason::FileChanged,
    }
}

fn own_share(view: &OwnShareView) -> OwnShare {
    OwnShare {
        active: view.ended.is_none(),
        end_reason: view.ended.flatten().map(end_reason),
        downloaded_by: view.downloaded_by.iter().map(|n| clean_name(n)).collect(),
        sending_to: view.sending_to.as_ref().map(|(name, _)| clean_name(name)),
        sending_percent: view.sending_to.as_ref().map_or(0, |(_, p)| *p),
        waiting: u32::try_from(view.waiting).unwrap_or(u32::MAX),
    }
}

/// The card for the app.
pub(crate) fn file_card(view: &FileCardView) -> FileCard {
    FileCard {
        share_id: view.share_id.clone(),
        name: view.name.clone(),
        size: view.size,
        mime: view.mime.clone(),
        sha256: view.sha256.clone(),
        expires_at_ms: i64::try_from(view.expires.saturating_mul(1000)).unwrap_or(i64::MAX),
        sender_name: clean_name(&view.sender_name),
        own: view.own,
        risky: view.risky,
        state: card_state(&view.state),
        download_block: view.download_block.map(download_block),
        share: view.share.as_ref().map(own_share),
    }
}

/// The chip for the app.
pub(crate) fn file_chip(view: &ChipView) -> FileChip {
    let state = match &view.state {
        ChipState::Ready => FileChipState::Ready,
        // Folders are not shared from the phone (FR-5.110); a zip would still be a check.
        ChipState::Zipping { done, total } | ChipState::Checking { done, total } => {
            FileChipState::Checking {
                done: *done,
                total: *total,
            }
        }
        ChipState::Failed(error) => FileChipState::Failed {
            error: match error {
                ChipError::TooLarge(_) => FileChipError::TooLarge,
                ChipError::Unreadable(_) => FileChipError::Unreadable,
                ChipError::ServerRefused(detail) => FileChipError::ServerRefused {
                    detail: detail.clone(),
                },
                ChipError::Other(detail) => FileChipError::Other {
                    detail: detail.clone(),
                },
            },
        },
        ChipState::Sent => FileChipState::Sent,
    };
    FileChip {
        id: view.id,
        name: view.name.clone(),
        size: view.size,
        state,
    }
}

/// The bridge's copies of shared files: one folder per copy, so two files of the same name
/// never collide.
pub(crate) struct Copies {
    root: PathBuf,
    /// Copies that are chips in the message field, by chip id.
    chips: HashMap<u64, PathBuf>,
    /// Copies behind active shares, by share id.
    shares: HashMap<String, PathBuf>,
}

pub(crate) type SharedCopies = Arc<Mutex<Copies>>;

/// Deletes the folder of a copy; a failure is logged without the name.
fn remove_copy(dir: &Path) {
    if let Err(e) = std::fs::remove_dir_all(dir)
        && e.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(error = %e, "deleting the copy of a shared file failed");
    }
}

/// A file name that stays inside its folder: path parts and control characters go.
fn copy_name(name: &str) -> String {
    let base = name.rsplit(['/', '\\']).next().unwrap_or_default();
    let mut clean: String = base.chars().filter(|c| !c.is_control()).collect();
    let trimmed = clean.trim_matches(|c: char| c == '.' || c.is_whitespace());
    clean = if trimmed.is_empty() {
        "file".to_owned()
    } else {
        trimmed.to_owned()
    };
    if clean.len() > MAX_COPY_NAME {
        let mut end = MAX_COPY_NAME;
        while !clean.is_char_boundary(end) {
            end -= 1;
        }
        clean.truncate(end);
    }
    clean
}

fn random_hex() -> Result<String, BridgeError> {
    let mut bytes = [0u8; 8];
    getrandom::fill(&mut bytes)
        .map_err(|e| BridgeError::internal(format!("no random numbers: {e}")))?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}

impl Copies {
    /// Starts with an empty folder: copies of an earlier run belong to shares that ended with it.
    pub(crate) fn new(data_dir: &Path) -> Self {
        let root = data_dir.join(COPIES_DIR);
        remove_copy(&root);
        Self {
            root,
            chips: HashMap::new(),
            shares: HashMap::new(),
        }
    }

    /// A new path for the copy of a file called `name`; its folder exists.
    fn target(&self, name: &str) -> Result<PathBuf, BridgeError> {
        let dir = self.root.join(random_hex()?);
        std::fs::create_dir_all(&dir).map_err(|e| BridgeError::Io {
            detail: e.to_string(),
        })?;
        Ok(dir.join(copy_name(name)))
    }

    /// The folder of a copy, if `path` is one of the bridge's copies.
    fn folder_of(&self, path: &Path) -> Option<PathBuf> {
        let dir = path.parent()?;
        (dir.parent() == Some(self.root.as_path()) && path.file_name().is_some())
            .then(|| dir.to_path_buf())
    }

    fn chip_added(&mut self, id: u64, folder: PathBuf) {
        self.chips.insert(id, folder);
    }

    fn chip_removed(&mut self, id: u64) {
        if let Some(folder) = self.chips.remove(&id) {
            remove_copy(&folder);
        }
    }

    fn chip_sent(&mut self, id: u64, share_id: String) {
        if let Some(folder) = self.chips.remove(&id) {
            self.shares.insert(share_id, folder);
        }
    }

    /// An own card changed: a share that ended no longer needs its copy.
    fn card_changed(&mut self, card: &FileCardView) {
        let ended = card.share.as_ref().is_some_and(|s| s.ended.is_some());
        if card.own
            && ended
            && let Some(folder) = self.shares.remove(&card.share_id)
        {
            remove_copy(&folder);
        }
    }

    /// The engine object goes: every share ends with it.
    fn clear(&mut self) {
        self.chips.clear();
        self.shares.clear();
        remove_copy(&self.root);
    }
}

/// Looks at every engine event for the ends of own shares, also after the connection ended.
pub(crate) fn observe(copies: &SharedCopies, event: &EngineEvent) {
    if let EngineEvent::FileCardChanged(card) = event {
        lock(copies).card_changed(card);
    }
}

/// Deletes the copies when the engine object goes.
pub(crate) fn release(copies: &SharedCopies) {
    lock(copies).clear();
}

/// The folder the engine saves downloads into, given its data folder.
pub(crate) fn downloads_dir(data_dir: &Path) -> PathBuf {
    data_dir.join(DOWNLOADS_DIR)
}

/// Deletes downloads older than `max_age_days`: their message is at least that old, so the
/// history retention removed it (FR-5.53). Keeps everything without a retention period. Returns
/// how many files were deleted.
pub(crate) fn sweep_downloads(dir: &Path, max_age_days: Option<u32>, now: SystemTime) -> usize {
    let Some(days) = max_age_days else {
        return 0;
    };
    let Some(cutoff) = now.checked_sub(Duration::from_secs(u64::from(days) * 24 * 60 * 60)) else {
        return 0;
    };
    let mut deleted = 0;
    let mut folders = vec![dir.to_path_buf()];
    while let Some(folder) = folders.pop() {
        let Ok(entries) = std::fs::read_dir(&folder) else {
            continue;
        };
        for entry in entries.flatten() {
            let Ok(meta) = entry.metadata() else {
                continue;
            };
            if meta.is_dir() {
                folders.push(entry.path());
            } else if meta.modified().is_ok_and(|m| m < cutoff) {
                match std::fs::remove_file(entry.path()) {
                    Ok(()) => deleted += 1,
                    Err(e) => tracing::warn!(error = %e, "deleting an old download failed"),
                }
            }
        }
    }
    deleted
}

/// Runs the sweep off the caller's thread with the retention setting as it is now.
pub(crate) fn sweep_in_background(
    engine: &Engine,
    data_dir: &Path,
    runtime: &tokio::runtime::Handle,
) {
    let days = match engine.settings() {
        Ok(settings) => settings.history_max_age_days,
        Err(e) => {
            tracing::warn!(error = %e, "reading the history setting for downloads failed");
            return;
        }
    };
    let dir = downloads_dir(data_dir);
    runtime.spawn_blocking(move || {
        let deleted = sweep_downloads(&dir, days, SystemTime::now());
        if deleted > 0 {
            tracing::debug!(deleted, "deleted downloads of deleted messages");
        }
    });
}

/// The largest file the app may offer, 2 GiB; a bigger one is refused before it is copied.
#[uniffi::export]
pub fn file_share_max_size() -> u64 {
    MAX_FILE_SIZE
}

#[uniffi::export]
impl MumcordEngine {
    /// Whether files can be shared and downloaded on the connected server; none when they can.
    /// Ask when the attach menu opens: the relay can come and go during a session.
    pub fn file_sharing_unavailable(&self) -> Result<Option<FileSharingUnavailable>, BridgeError> {
        let server = connected_server(&self.connection)?;
        Ok(self
            .engine
            .files_availability(server)
            .err()
            .map(unavailable))
    }

    /// A path to copy a picked file called `name` to; its folder exists. Pass the copy to
    /// [`MumcordEngine::file_chip_add`]. Copy only files up to [`file_share_max_size`].
    pub fn file_copy_target(&self, name: String) -> Result<String, BridgeError> {
        let path = lock(&self.copies).target(&name)?;
        Ok(path.to_string_lossy().into_owned())
    }

    /// Adds the copy at `path` (from [`MumcordEngine::file_copy_target`]) as a chip of the
    /// message field. A file over 2 GB or one that cannot be read gives a failed chip. The copy
    /// is deleted with the chip, or when its share ends.
    pub fn file_chip_add(&self, path: String) -> Result<FileChip, BridgeError> {
        let path = PathBuf::from(path);
        let folder = lock(&self.copies)
            .folder_of(&path)
            .ok_or_else(|| BridgeError::invalid("not a copy from file_copy_target"))?;
        let view = self.engine.files_chip_add(path);
        lock(&self.copies).chip_added(view.id, folder);
        Ok(file_chip(&view))
    }

    /// Removes a chip from the message field and deletes its copy.
    pub fn file_chip_remove(&self, chip_id: u64) {
        self.engine.files_chip_remove(chip_id);
        lock(&self.copies).chip_removed(chip_id);
    }

    /// Shares the chips in the channel `chat`: computes each checksum ("Checking…"), then posts
    /// one offer message per file (FR-7.14). Returns the posted own messages; a chip that failed
    /// stays in the message field with its reason. Files are shared in channels only.
    pub async fn send_files(
        &self,
        chat: ChatId,
        chip_ids: Vec<u64>,
    ) -> Result<Vec<ChatMessage>, BridgeError> {
        let ChatId::Channel { channel_id } = chat else {
            return Err(BridgeError::invalid("files are shared in channels only"));
        };
        let (engine, connection, state, copies) = (
            self.engine.clone(),
            self.connection.clone(),
            self.chat.clone(),
            self.copies.clone(),
        );
        self.run(async move {
            let server = connected_server(&connection)?;
            let me =
                crate::chat::Me::of(&connection, &state).ok_or_else(BridgeError::not_connected)?;
            let mut posted = Vec::new();
            // One chip at a time, as the engine does, so each copy is known to its share.
            for id in chip_ids {
                for view in engine.files_send(server, channel_id, vec![id]).await? {
                    if let Some(card) = &view.file {
                        lock(&copies).chip_sent(id, card.share_id.clone());
                    }
                    posted.push(crate::chat::message(&engine, view, &me, &state));
                }
            }
            Ok(posted)
        })
        .await
        .map(|value| self.filter.mask(value))
    }

    /// "Stop sharing" on an own card (FR-7.15): the card shows "Sharing ended" and the copy is
    /// deleted.
    pub fn file_stop_sharing(&self, share_id: String) {
        self.engine.files_stop(&share_id);
    }

    /// Starts the download of a card after the user confirmed it (FR-7.22). The card reports
    /// the progress; the file stays in the app's own storage.
    pub async fn download_file(&self, share_id: String) -> Result<(), BridgeError> {
        let (engine, connection, folder) = (
            self.engine.clone(),
            self.connection.clone(),
            downloads_dir(&self.data_dir),
        );
        self.run(async move {
            let server = connected_server(&connection)?;
            Ok(engine.files_download(server, &share_id, &folder)?)
        })
        .await
    }

    /// "Cancel" of a waiting or running download: the partial file is deleted (FR-7.28).
    pub fn cancel_file_download(&self, share_id: String) -> Result<(), BridgeError> {
        let server = connected_server(&self.connection)?;
        self.engine.files_cancel(server, &share_id);
        Ok(())
    }

    /// Where a downloaded and checked file is, for "Open" and "Save". `NotFound` when it was
    /// deleted meanwhile.
    pub fn downloaded_file_path(&self, share_id: String) -> Result<String, BridgeError> {
        let server = connected_server(&self.connection)?;
        let path = self
            .engine
            .files_saved_path(server, &share_id)
            .map_err(|_| BridgeError::NotFound {
                detail: "the file is no longer on this phone".to_owned(),
            })?;
        Ok(path.to_string_lossy().into_owned())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use mumcord_engine::store::FilesMaxSize;

    fn view(state: CardState) -> FileCardView {
        FileCardView {
            share_id: "0123456789abcdef0123456789abcdef".into(),
            name: "clip.mp4".into(),
            size: 42,
            mime: "video/mp4".into(),
            sha256: "a".repeat(64),
            expires: 1_000,
            sender_name: "Ali\u{202e}ce".into(),
            own: false,
            risky: false,
            state,
            download_block: None,
            share: None,
        }
    }

    #[test]
    fn a_card_keeps_the_offer_and_cleans_the_sender() {
        let card = file_card(&view(CardState::Available));
        assert_eq!(card.name, "clip.mp4");
        assert_eq!(card.size, 42);
        assert_eq!(card.expires_at_ms, 1_000_000);
        assert_eq!(card.state, FileCardState::Available);
        assert!(
            !card.sender_name.contains('\u{202e}'),
            "bidi controls are removed"
        );
    }

    #[test]
    fn card_states_map_one_to_one() {
        let done = file_card(&view(CardState::Done {
            path: "/data/downloads/Mumcord/clip.mp4".into(),
        }));
        assert_eq!(done.state, FileCardState::Done);
        let queued = file_card(&view(CardState::Queued { position: 2 }));
        assert_eq!(queued.state, FileCardState::Queued { position: 2 });
        let failed = file_card(&view(CardState::Failed(FailReason::NoSpace(
            "/data/downloads".into(),
        ))));
        assert_eq!(
            failed.state,
            FileCardState::Failed {
                reason: FileFailure::NoSpace
            }
        );
        let relay = file_card(&view(CardState::Failed(FailReason::Connect(Some(
            RelayUnavailable::NotRegistered,
        )))));
        assert_eq!(
            relay.state,
            FileCardState::Failed {
                reason: FileFailure::RelayConnect {
                    problem: Some(FileRelayProblem::RegisteredOnly)
                }
            }
        );
        let offline = file_card(&view(CardState::Unavailable(Unavailable::SenderOffline)));
        assert_eq!(
            offline.state,
            FileCardState::Unavailable {
                reason: FileUnavailableReason::SenderOffline
            }
        );
    }

    #[test]
    fn download_blocks_carry_their_reason() {
        let mut v = view(CardState::Available);
        v.download_block = Some(DownloadBlock::Unavailable(FilesUnavailable::NoRelay));
        assert_eq!(
            file_card(&v).download_block,
            Some(FileDownloadBlock::Unavailable {
                reason: FileSharingUnavailable::NoRelay
            })
        );
        v.download_block = Some(DownloadBlock::TooLarge(FilesMaxSize::G1));
        assert_eq!(
            file_card(&v).download_block,
            Some(FileDownloadBlock::TooLarge {
                limit_bytes: 1024 * 1024 * 1024
            })
        );
        assert_eq!(
            unavailable(FilesUnavailable::P2pMode(P2pMode::DirectOnly)),
            FileSharingUnavailable::PeerToPeerDirectOnly
        );
        assert_eq!(
            unavailable(FilesUnavailable::P2pMode(P2pMode::Off)),
            FileSharingUnavailable::PeerToPeerOff
        );
    }

    #[test]
    fn an_own_share_lists_downloads_and_the_running_transfer() {
        let mut v = view(CardState::Available);
        v.own = true;
        v.download_block = Some(DownloadBlock::Own);
        v.share = Some(OwnShareView {
            ended: None,
            downloaded_by: vec!["Bob".into()],
            sending_to: Some(("Carol".into(), 41)),
            waiting: 2,
        });
        let share = file_card(&v).share.expect("own share");
        assert!(share.active);
        assert_eq!(share.downloaded_by, vec!["Bob".to_owned()]);
        assert_eq!(share.sending_to.as_deref(), Some("Carol"));
        assert_eq!(share.sending_percent, 41);
        assert_eq!(share.waiting, 2);
        v.share = Some(OwnShareView {
            ended: Some(Some(EndReason::Stopped)),
            downloaded_by: Vec::new(),
            sending_to: None,
            waiting: 0,
        });
        let ended = file_card(&v).share.expect("own share");
        assert!(!ended.active);
        assert_eq!(ended.end_reason, Some(ShareEndReason::Stopped));
    }

    #[test]
    fn chips_map_their_states() {
        let chip = |state| {
            file_chip(&ChipView {
                id: 3,
                name: "big.mov".into(),
                size: None,
                state,
            })
            .state
        };
        assert_eq!(
            chip(ChipState::Failed(ChipError::TooLarge("big.mov".into()))),
            FileChipState::Failed {
                error: FileChipError::TooLarge
            }
        );
        assert_eq!(
            chip(ChipState::Checking { done: 1, total: 4 }),
            FileChipState::Checking { done: 1, total: 4 }
        );
        assert_eq!(chip(ChipState::Sent), FileChipState::Sent);
    }

    #[test]
    fn copy_names_stay_inside_their_folder() {
        assert_eq!(copy_name("../../etc/passwd"), "passwd");
        assert_eq!(copy_name("C:\\x\\video.mp4"), "video.mp4");
        assert_eq!(copy_name("..."), "file");
        assert_eq!(copy_name("a\u{0}b.txt"), "ab.txt");
        assert!(copy_name(&"ä".repeat(300)).len() <= MAX_COPY_NAME);
    }

    #[test]
    fn copies_are_deleted_with_their_chip_or_when_the_share_ends() {
        let data = tempfile::tempdir().expect("tempdir");
        let leftover = data.path().join(COPIES_DIR).join("old");
        std::fs::create_dir_all(&leftover).expect("leftover");
        let mut copies = Copies::new(data.path());
        assert!(!leftover.exists(), "copies of an earlier run are deleted");

        let removed = copies.target("a.mp4").expect("target");
        std::fs::write(&removed, b"a").expect("write");
        let folder = copies.folder_of(&removed).expect("own copy");
        copies.chip_added(1, folder.clone());
        copies.chip_removed(1);
        assert!(!folder.exists());

        let shared = copies.target("b.mp4").expect("target");
        std::fs::write(&shared, b"b").expect("write");
        copies.chip_added(2, copies.folder_of(&shared).expect("own copy"));
        copies.chip_sent(2, "s1".into());
        let mut card = view(CardState::Available);
        card.share_id = "s1".into();
        card.own = true;
        card.share = Some(OwnShareView {
            ended: None,
            downloaded_by: Vec::new(),
            sending_to: None,
            waiting: 0,
        });
        copies.card_changed(&card);
        assert!(shared.exists(), "an active share keeps its copy");
        card.share = Some(OwnShareView {
            ended: Some(Some(EndReason::LeftServer)),
            downloaded_by: Vec::new(),
            sending_to: None,
            waiting: 0,
        });
        copies.card_changed(&card);
        assert!(!shared.exists(), "an ended share deletes its copy");

        assert!(copies.folder_of(Path::new("/etc/passwd")).is_none());
        let kept = copies.target("c.mp4").expect("target");
        std::fs::write(&kept, b"c").expect("write");
        copies.clear();
        assert!(!kept.exists(), "the engine going deletes all copies");
    }

    #[test]
    fn downloads_older_than_the_history_go() {
        let dir = tempfile::tempdir().expect("tempdir");
        let nested = dir.path().join("Mumcord");
        std::fs::create_dir_all(&nested).expect("dir");
        let file = nested.join("clip.mp4");
        std::fs::write(&file, b"x").expect("write");
        let now = SystemTime::now();
        assert_eq!(
            sweep_downloads(dir.path(), None, now + Duration::from_secs(1 << 30)),
            0
        );
        assert_eq!(
            sweep_downloads(dir.path(), Some(30), now),
            0,
            "a new download stays"
        );
        let later = now + Duration::from_secs(31 * 24 * 60 * 60);
        assert_eq!(sweep_downloads(dir.path(), Some(30), later), 1);
        assert!(!file.exists());
        assert_eq!(
            sweep_downloads(&dir.path().join("missing"), Some(1), later),
            0
        );
    }
}
