package ohos_app_cangjie_entry.pages

import ohos_app_cangjie_entry.core.storage.{PresentationStringsSnapshot, currentPresentationStrings}

import ohos_app_cangjie_entry.core.storage.trSource
import ohos_app_cangjie_entry.core.storage.{PresentationSnapshot, currentPresentation}
import kit.ArkUI.*
import ohos.arkui.state_macro_manage.*
import kit.PerformanceAnalysisKit.Hilog
import std.collection.{ArrayList, HashMap}
import ohos_app_cangjie_entry.models.Message
import ohos_app_cangjie_entry.services.*
import ohos_app_cangjie_entry.components.{ImageItem, VideoData, getVoicePlayerManager}
import ohos_app_cangjie_entry.core.mtproto.*
import ohos_app_cangjie_entry.router.*
import ohos_app_cangjie_entry.utils.{isWhitelistedUrl, decodeTinyThumbnailToDataUrl}
import std.convert.*
import ohos.resource.__GenerateResource__
import kit.CoreFileKit.*
import kit.AbilityKit.{Want, Flags}

// ProfileSharedMediaPanes — the tab strip and inline shared-media panes of a profile page.
//
// iOS: PeerInfoPaneContainerNode. The profile shows one tab per category that has content, in the
// order built by peerInfoAvailableMediaPanes (PeerInfoData.swift): Media, Files, Audio, Voice,
// Links, GIFs, with Members inserted first for groups and Groups (groups in common) appended last
// for users. A category with nothing in it gets no tab, the tabs stay hidden until every category
// has reported, and the selected category's content is laid out in the profile itself rather than
// on a separate screen.
//
// The component owns the tabs and the six media panes. The host page owns:
//   - the Members and Groups pane content (it holds the member list / the common groups), shown
//     while onTabChanged reports PROFILE_PANE_MEMBERS / PROFILE_PANE_GROUPS;
//   - the full-screen viewers, because an overlay has to sit above the host's scroll container:
//     onOpenImages / onOpenVideo / onOpenGif hand the host what to show;
//   - the scroll container: the host bumps loadMoreTick when it reaches the end, and the selected
//     pane fetches its next page.
//
// Threading (S-001): spawn { ... } for network and file work, launch { ... } to write @State.

public let PROFILE_PANE_MEMBERS: String = "members"
public let PROFILE_PANE_MEDIA: String = "media"
public let PROFILE_PANE_FILES: String = "files"
public let PROFILE_PANE_AUDIO: String = "audio"
public let PROFILE_PANE_VOICE: String = "voice"
public let PROFILE_PANE_LINKS: String = "links"
public let PROFILE_PANE_GIFS: String = "gifs"
public let PROFILE_PANE_GROUPS: String = "groups"

private let PANE_PAGE_SIZE: Int32 = 60
private let PANE_GRID_GAP: Float64 = 2.0
private let PANE_FILE_URI_BUNDLE: String = "com.hmcangjie.messenger"

@Component
public class ProfileSharedMediaPanes {
    @StorageLink["presentationStrings"] var sourceLocalizationPresentation: PresentationStringsSnapshot = currentPresentationStrings()

    // Follows the app theme when true (the group / channel profile does); fixed light colours
    // otherwise, matching the user profile page around it.
    @StorageLink["presentation"] var presentation: PresentationSnapshot = currentPresentation()
    public var themed: Bool = false

    public var peerType: String = "user"
    public var peerId: Int64 = 0
    // Whether the host has a Members pane to show (groups whose member list is visible).
    @Prop @Watch[onHostTabsChanged] var hasMembers: Bool
    // Whether the host has a Groups pane to show (users with groups in common).
    @Prop @Watch[onHostTabsChanged] var hasGroups: Bool
    // Bumped by the host each time its scroll container reaches the end.
    @Prop @Watch[onLoadMoreTick] var loadMoreTick: Int64

    public var onTabChanged: (String) -> Unit = { _key: String => }
    public var onOpenImages: (ArrayList<ImageItem>, Int64) -> Unit = { _images: ArrayList<ImageItem>, _index: Int64 => }
    public var onOpenVideo: (VideoData) -> Unit = { _video: VideoData => }
    public var onOpenGif: (String, Bool) -> Unit = { _path: String, _isVideo: Bool => }
    public var onToast: (String) -> Unit = { _msg: String => }

    @State var selectedTab: String = ""
    // True once all six categories have answered (iOS: availablePanes stays nil until then).
    @State var ready: Bool = false

    @State var mediaItems: ArrayList<Message> = ArrayList<Message>()
    @State var fileItems: ArrayList<Message> = ArrayList<Message>()
    @State var audioItems: ArrayList<Message> = ArrayList<Message>()
    @State var voiceItems: ArrayList<Message> = ArrayList<Message>()
    @State var linkItems: ArrayList<Message> = ArrayList<Message>()
    @State var gifItems: ArrayList<Message> = ArrayList<Message>()

    // message id → "m"-size thumbnail (file://)
    @State var thumbPaths: HashMap<Int64, String> = HashMap<Int64, String>()
    @State var busyMessageId: Int64 = 0
    @State var playingMessageId: Int64 = 0
    @State var loadingMore: Bool = false
    @State var paneWidthVp: Float64 = 0.0

    private var started: Bool = false
    private var answeredCount: Int64 = 0
    // Categories whose last page came back short: nothing older to fetch.
    private var exhausted: HashMap<String, Bool> = HashMap<String, Bool>()

    // ─── Loading ─────────────────────────────────────────────────────────────

    private func ensureLoaded(): Unit {
        if (this.started || this.peerId == 0) { return }
        this.started = true
        getVoicePlayerManager().setOnFinished({ finishedId: Int64 =>
            launch {
                if (this.playingMessageId == finishedId) { this.playingMessageId = 0 }
            }
        })
        for (key in [PROFILE_PANE_MEDIA, PROFILE_PANE_FILES, PROFILE_PANE_AUDIO, PROFILE_PANE_VOICE,
            PROFILE_PANE_LINKS, PROFILE_PANE_GIFS]) {
            this.loadFirstPage(key)
        }
    }

    private func loadFirstPage(key: String): Unit {
        let _ = spawn {
            let items = this.fetchItems(key, Int32(0))
            launch {
                this.setItems(key, items)
                if (Int64(items.size) < Int64(PANE_PAGE_SIZE)) { this.exhausted[key] = true }
                this.answeredCount += 1
                if (this.answeredCount >= 6) {
                    this.ready = true
                    this.reconcileSelection()
                }
            }
            if (key == PROFILE_PANE_MEDIA || key == PROFILE_PANE_GIFS) { this.downloadThumbnails(items) }
        }
    }

    /** The selected pane's next (older) page; the host calls this through loadMoreTick. */
    private func loadNextPage(): Unit {
        let key = this.selectedTab
        if (!this.ready || this.loadingMore || key.isEmpty() || key == PROFILE_PANE_GROUPS ||
            key == PROFILE_PANE_MEMBERS) {
            return
        }
        if (this.exhausted.contains(key)) { return }
        let current = this.itemsFor(key)
        if (current.isEmpty()) { return }
        let oldestId = current[current.size - 1].id
        this.loadingMore = true
        let _ = spawn {
            let more = this.fetchItems(key, Int32(oldestId))
            launch {
                let merged = ArrayList<Message>()
                let seen = HashMap<Int64, Bool>()
                for (m in this.itemsFor(key)) {
                    merged.add(m)
                    seen[m.id] = true
                }
                var added: Int64 = 0
                for (m in more) {
                    if (!seen.contains(m.id)) {
                        merged.add(m)
                        added += 1
                    }
                }
                if (added == 0 || Int64(more.size) < Int64(PANE_PAGE_SIZE)) { this.exhausted[key] = true }
                if (added > 0) { this.setItems(key, merged) }
                this.loadingMore = false
            }
            if (key == PROFILE_PANE_MEDIA || key == PROFILE_PANE_GIFS) { this.downloadThumbnails(more) }
        }
    }

    private func filterFor(key: String): TLObject {
        if (key == PROFILE_PANE_MEDIA) { return InputMessagesFilterPhotoVideo() }
        if (key == PROFILE_PANE_FILES) { return InputMessagesFilterDocument() }
        if (key == PROFILE_PANE_AUDIO) { return InputMessagesFilterMusic() }
        if (key == PROFILE_PANE_VOICE) { return InputMessagesFilterVoice() }
        if (key == PROFILE_PANE_LINKS) { return InputMessagesFilterUrl() }
        return InputMessagesFilterGif()
    }

    /** One page of a category, newest first; offsetId 0 starts from the latest message. */
    private func fetchItems(key: String, offsetId: Int32): ArrayList<Message> {
        let result = ArrayList<Message>()
        try {
            let msgSvc = getRealMessageService()
            let response = msgSvc.searchMessages(this.peerType, this.peerId, "", this.filterFor(key), PANE_PAGE_SIZE,
                offsetId: offsetId)
            let parsed = msgSvc.parseMessages(response, getCurrentUserId(), HashMap<Int64, String>(),
                conversationPeerType: this.peerType, conversationPeerId: this.peerId)
            var i = parsed.size - 1
            while (i >= 0) {
                let m = parsed[i]
                if (key == PROFILE_PANE_MEDIA) {
                    if (m.photoId != 0 || m.documentId != 0) { result.add(m) }
                } else if (key == PROFILE_PANE_LINKS) {
                    result.add(m)
                } else if (m.documentId != 0) {
                    result.add(m)
                }
                i -= 1
            }
            Hilog.info(0, "CjTelegram", "[ProfilePanes] fetchItems(${key}, offset=${offsetId}) → ${result.size} items")
        } catch (e: Exception) {
            Hilog.info(0, "CjTelegram", "[ProfilePanes] fetchItems(${key}) error: ${e}")
        }
        return result
    }

    private func itemsFor(key: String): ArrayList<Message> {
        if (key == PROFILE_PANE_MEDIA) { return this.mediaItems }
        if (key == PROFILE_PANE_FILES) { return this.fileItems }
        if (key == PROFILE_PANE_AUDIO) { return this.audioItems }
        if (key == PROFILE_PANE_VOICE) { return this.voiceItems }
        if (key == PROFILE_PANE_LINKS) { return this.linkItems }
        if (key == PROFILE_PANE_GIFS) { return this.gifItems }
        return ArrayList<Message>()
    }

    private func setItems(key: String, items: ArrayList<Message>): Unit {
        if (key == PROFILE_PANE_MEDIA) {
            this.mediaItems = items
        } else if (key == PROFILE_PANE_FILES) {
            this.fileItems = items
        } else if (key == PROFILE_PANE_AUDIO) {
            this.audioItems = items
        } else if (key == PROFILE_PANE_VOICE) {
            this.voiceItems = items
        } else if (key == PROFILE_PANE_LINKS) {
            this.linkItems = items
        } else if (key == PROFILE_PANE_GIFS) {
            this.gifItems = items
        }
    }

    // ─── Tabs ────────────────────────────────────────────────────────────────

    private func hasPane(key: String): Bool {
        if (key == PROFILE_PANE_MEMBERS) { return this.hasMembers }
        if (key == PROFILE_PANE_GROUPS) { return this.hasGroups }
        return this.ready && !this.itemsFor(key).isEmpty()
    }

    private func availableCount(): Int64 {
        var count: Int64 = 0
        for (key in [PROFILE_PANE_MEMBERS, PROFILE_PANE_MEDIA, PROFILE_PANE_FILES, PROFILE_PANE_AUDIO,
            PROFILE_PANE_VOICE, PROFILE_PANE_LINKS, PROFILE_PANE_GIFS, PROFILE_PANE_GROUPS]) {
            if (this.hasPane(key)) { count += 1 }
        }
        return count
    }

    /** Keeps the selection on a tab that exists: the first available one when it does not. */
    private func reconcileSelection(): Unit {
        if (!this.ready) { return }
        if (!this.selectedTab.isEmpty() && this.hasPane(this.selectedTab)) { return }
        var first = ""
        for (key in [PROFILE_PANE_MEMBERS, PROFILE_PANE_MEDIA, PROFILE_PANE_FILES, PROFILE_PANE_AUDIO,
            PROFILE_PANE_VOICE, PROFILE_PANE_LINKS, PROFILE_PANE_GIFS, PROFILE_PANE_GROUPS]) {
            if (first.isEmpty() && this.hasPane(key)) { first = key }
        }
        if (first != this.selectedTab) { this.selectTab(first) }
    }

    private func selectTab(key: String): Unit {
        if (this.selectedTab == key) { return }
        this.selectedTab = key
        this.onTabChanged(key)
    }

    private func onHostTabsChanged(): Unit {
        this.reconcileSelection()
    }

    private func onLoadMoreTick(): Unit {
        this.loadNextPage()
    }

    // ─── Thumbnails ──────────────────────────────────────────────────────────

    private func isPhoto(m: Message): Bool { return m.photoId != 0 }

    private func strippedThumbFor(m: Message): String {
        if (m.documentThumbnailPath.size > 0) { return m.documentThumbnailPath }
        if (m.strippedThumb.size > 0) { return decodeTinyThumbnailToDataUrl(m.strippedThumb) }
        return ""
    }

    /** Best thumbnail on hand for a grid cell: the downloaded "m" size, else the inline stripped one. */
    private func thumbFor(m: Message): String {
        match (this.thumbPaths.get(m.id)) {
            case Some(p) => return p
            case None => return this.strippedThumbFor(m)
        }
    }

    /** Same on-disk locations as ChatRoomViewModel (photos/photo_<id>_m.jpg, thumbs/thumb_<docId>.jpg). */
    private func downloadThumbnails(items: ArrayList<Message>): Unit {
        let filesDir = getAppFilesDir()
        if (filesDir.isEmpty()) { return }
        let photoDir = filesDir + "/photos"
        let thumbDir = filesDir + "/thumbs"
        try { FileIo.mkdir(photoDir) } catch (_e: Exception) {}
        try { FileIo.mkdir(thumbDir) } catch (_e: Exception) {}
        let downloadService = getFileDownloadService()
        for (m in items) {
            var path = ""
            try {
                if (m.photoId != 0) {
                    path = photoDir + "/photo_${m.photoId}_m.jpg"
                    if (!paneFileExists(path)) {
                        let bytes = downloadService.downloadPhoto(m.photoId, m.photoAccessHash, m.photoFileReference, thumbSize: "m")
                        if (bytes.size > 0) { paneWriteFile(path, bytes) } else { path = "" }
                    }
                } else if (m.documentId != 0) {
                    path = thumbDir + "/thumb_${m.documentId}.jpg"
                    if (!paneFileExists(path)) {
                        let bytes = downloadService.downloadDocumentThumb(m.documentId, m.documentAccessHash,
                            m.documentFileReference, thumbSize: "m", dcId: m.documentDcId)
                        if (bytes.size > 0) { paneWriteFile(path, bytes) } else { path = "" }
                    }
                }
            } catch (e: Exception) {
                Hilog.info(0, "CjTelegram", "[ProfilePanes] thumb download failed for msg ${m.id}: ${e}")
                path = ""
            }
            if (path.size > 0) {
                let uri = "file://" + path
                let msgId = m.id
                launch {
                    let updated = HashMap<Int64, String>()
                    for ((k, v) in this.thumbPaths) { updated[k] = v }
                    updated[msgId] = uri
                    this.thumbPaths = updated
                }
            }
        }
    }

    // ─── Opening items ───────────────────────────────────────────────────────

    /** Media cell: a photo opens the host's image viewer (thumbnail first, full size swapped in); a video is downloaded, then played. */
    private func openMediaItem(m: Message): Unit {
        if (this.isPhoto(m)) {
            let images = ArrayList<ImageItem>()
            var targetIndex: Int64 = 0
            var idx: Int64 = 0
            for (it in this.mediaItems) {
                if (!this.isPhoto(it)) { continue }
                let cached = this.cachedFullResPhotoPath(it)
                let url = if (cached.size > 0) { cached } else { this.thumbFor(it) }
                if (url.size == 0) { continue }
                images.add(ImageItem(url: url, photoId: it.photoId, caption: it.content, senderName: it.senderName,
                    timeText: it.time, msgId: it.id))
                if (it.id == m.id) { targetIndex = idx }
                idx += 1
            }
            if (images.isEmpty()) { return }
            this.onOpenImages(images, targetIndex)
            let target = m
            let _ = spawn {
                let fullUri = this.downloadFullResPhoto(target)
                if (fullUri.size > 0) {
                    let photoId = target.photoId
                    launch {
                        for (img in images) {
                            if (img.photoId == photoId) { img.url = fullUri }
                        }
                    }
                }
            }
            return
        }
        if (m.documentId == 0) { return }
        if (this.busyMessageId == m.id) { return }
        this.busyMessageId = m.id
        let thumb = this.thumbFor(m)
        let duration = m.videoDuration
        let caption = m.content
        let target = m
        let _ = spawn {
            let uri = this.downloadVideoForPlayback(target)
            launch {
                this.busyMessageId = 0
                if (uri.size == 0) {
                    this.onToast("Could not download video")
                    return
                }
                this.onOpenVideo(VideoData(url: uri, duration: duration, thumbnailUrl: thumb, caption: caption))
            }
        }
    }

    private func cachedFullResPhotoPath(m: Message): String {
        let filesDir = getAppFilesDir()
        if (filesDir.isEmpty() || m.photoId == 0) { return "" }
        let photoDir = filesDir + "/photos"
        let sizeType = if (m.photoLargestType.size > 0) { m.photoLargestType } else { "y" }
        for (t in [sizeType, "y", "x"]) {
            let p = photoDir + "/photo_${m.photoId}_${t}.jpg"
            if (paneFileExists(p)) { return "file://" + p }
        }
        return ""
    }

    private func downloadFullResPhoto(m: Message): String {
        let cached = this.cachedFullResPhotoPath(m)
        if (cached.size > 0) { return cached }
        let filesDir = getAppFilesDir()
        if (filesDir.isEmpty()) { return "" }
        let photoDir = filesDir + "/photos"
        try { FileIo.mkdir(photoDir) } catch (_e: Exception) {}
        let sizeType = if (m.photoLargestType.size > 0) { m.photoLargestType } else { "y" }
        let path = photoDir + "/photo_${m.photoId}_${sizeType}.jpg"
        try {
            let bytes = getFileDownloadService().downloadPhoto(m.photoId, m.photoAccessHash, m.photoFileReference, thumbSize: sizeType)
            if (bytes.size > 0) {
                paneWriteFile(path, bytes)
                return "file://" + path
            }
        } catch (e: Exception) {
            Hilog.info(0, "CjTelegram", "[ProfilePanes] full-res photo download failed: ${e}")
        }
        return ""
    }

    private func downloadVideoForPlayback(m: Message): String {
        let filesDir = getAppFilesDir()
        if (filesDir.isEmpty()) { return "" }
        let videoDir = filesDir + "/videos"
        try { FileIo.mkdir(videoDir) } catch (_e: Exception) {}
        let path = videoDir + "/video_${m.documentId}.mp4"
        if (paneFileExists(path) && paneFileSize(path) >= m.documentSize) { return "file://" + path }
        return this.downloadDocumentTo(m, path)
    }

    private func downloadDocumentTo(m: Message, path: String): String {
        try {
            let bytes = getFileDownloadService().downloadDocument(m.documentId, m.documentAccessHash, m.documentFileReference,
                m.documentDcId, fileSize: m.documentSize)
            if (bytes.size > 0) {
                paneWriteFile(path, bytes)
                return "file://" + path
            }
        } catch (e: Exception) {
            Hilog.info(0, "CjTelegram", "[ProfilePanes] document download failed: ${e}")
        }
        return ""
    }

    private func documentExtension(m: Message, fallback: String): String {
        if (m.documentFileName.size > 0) {
            let parts = m.documentFileName.split(".")
            if (parts.size > 1) { return "." + parts[parts.size - 1] }
        }
        return fallback
    }

    /** File row: downloaded into documents/, then handed to the system to open. */
    private func openFileItem(m: Message): Unit {
        if (m.documentId == 0 || this.busyMessageId == m.id) { return }
        let filesDir = getAppFilesDir()
        if (filesDir.isEmpty()) { return }
        let docDir = filesDir + "/documents"
        try { FileIo.mkdir(docDir) } catch (_e: Exception) {}
        let safeName = if (m.documentFileName.size > 0) { m.documentFileName.replace("/", "_") } else { "file_${m.documentId}" }
        let path = docDir + "/${m.documentId}_${safeName}"
        let mime = m.documentMimeType
        if (paneFileExists(path) && paneFileSize(path) >= m.documentSize) {
            this.openFileWithSystem("file://" + path, mime)
            return
        }
        this.busyMessageId = m.id
        let target = m
        let _ = spawn {
            let uri = this.downloadDocumentTo(target, path)
            launch {
                this.busyMessageId = 0
                if (uri.size == 0) {
                    this.onToast("Could not download file")
                    return
                }
                this.openFileWithSystem(uri, mime)
            }
        }
    }

    private func openFileWithSystem(fileUri: String, mimeType: String): Unit {
        match (getGlobalAbilityContext()) {
            case Some(ctx) =>
                let utdType = this.mimeToUtdType(mimeType)
                let path = if (fileUri.startsWith("file://")) { fileUri[7..fileUri.size] } else { fileUri }
                let shareUri = if (path.startsWith("/")) { "file://" + PANE_FILE_URI_BUNDLE + path } else { fileUri }
                let want = Want(
                    flags: Flags.FLAG_AUTH_READ_URI_PERMISSION,
                    uri: shareUri,
                    action: "ohos.want.action.viewData",
                    dataType: utdType
                )
                try {
                    ctx.startAbility(want)
                } catch (e: Exception) {
                    Hilog.info(0, "CjTelegram", "[ProfilePanes] openFile failed: ${e}")
                    this.onToast("No app can open this file")
                }
            case None =>
                Hilog.info(0, "CjTelegram", "[ProfilePanes] No context for openFile")
        }
    }

    private func mimeToUtdType(mime: String): String {
        if (mime.contains("pdf")) { return "general.pdf" }
        if (mime.contains("image")) { return "general.image" }
        if (mime.contains("video")) { return "general.video" }
        if (mime.contains("audio")) { return "general.audio" }
        if (mime.contains("text")) { return "general.plain-text" }
        if (mime.contains("zip") || mime.contains("rar") || mime.contains("7z")) { return "general.archive" }
        if (mime.contains("word") || mime.contains("doc")) { return "general.composite-content" }
        if (mime.contains("sheet") || mime.contains("xls")) { return "general.composite-content" }
        if (mime.contains("presentation") || mime.contains("ppt")) { return "general.composite-content" }
        return "general.object"
    }

    /** Link row: the in-app browser or the system one, as ChatRoomPage.openWebUrl decides. */
    private func openLinkItem(m: Message): Unit {
        let url = this.linkUrl(m)
        if (url.size == 0) { return }
        if (!isWhitelistedUrl(url)) {
            Hilog.info(0, "CjTelegram", "[ProfilePanes] openWebUrl blocked unsafe scheme")
            return
        }
        if (getBrowserService().isBotWebAppUrl(url)) {
            routerPush("WebAppPage", url)
            return
        }
        let (norm, mode) = getBrowserService().resolveUrl(url)
        match (mode) {
            case BrowserMode.InApp =>
                getBrowserTabRegistry().updateActiveTab(norm, "")
                routerPush("BrowserScreen", norm)
            case BrowserMode.External =>
                match (getGlobalAbilityContext()) {
                    case Some(ctx) =>
                        let want = Want(action: "ohos.want.action.viewData", uri: norm)
                        try {
                            ctx.startAbility(want)
                        } catch (e: Exception) {
                            Hilog.info(0, "CjTelegram", "[ProfilePanes] openWebUrl failed: ${e}")
                        }
                    case None =>
                        Hilog.info(0, "CjTelegram", "[ProfilePanes] No context for openWebUrl")
                }
        }
    }

    private func linkUrl(m: Message): String {
        if (m.webPageUrl.size > 0) { return m.webPageUrl }
        return paneFirstUrlInText(m.content)
    }

    /** Voice / Audio row: downloaded, then played by VoicePlayerManager; a second tap toggles pause. */
    private func playAudioItem(m: Message, isVoice: Bool): Unit {
        if (m.documentId == 0) { return }
        let player = getVoicePlayerManager()
        if (player.currentMessageId == m.id) {
            player.play(m.id, "", m.audioDuration)
            this.playingMessageId = if (player.isPlaying(m.id)) { m.id } else { 0 }
            return
        }
        if (this.busyMessageId == m.id) { return }
        let filesDir = getAppFilesDir()
        if (filesDir.isEmpty()) { return }
        let dir = if (isVoice) { filesDir + "/voices" } else { filesDir + "/documents" }
        try { FileIo.mkdir(dir) } catch (_e: Exception) {}
        let path = if (isVoice) {
            dir + "/voice_${m.documentId}" + this.documentExtension(m, ".ogg")
        } else {
            dir + "/audio_${m.documentId}" + this.documentExtension(m, ".mp3")
        }
        let msgId = m.id
        let duration = m.audioDuration
        if (paneFileExists(path) && paneFileSize(path) > 0) {
            player.play(msgId, "file://" + path, duration)
            this.playingMessageId = msgId
            return
        }
        this.busyMessageId = msgId
        let target = m
        let _ = spawn {
            let uri = this.downloadDocumentTo(target, path)
            launch {
                this.busyMessageId = 0
                if (uri.size == 0) {
                    this.onToast("Could not download audio")
                    return
                }
                getVoicePlayerManager().play(msgId, uri, duration)
                this.playingMessageId = msgId
            }
        }
    }

    /** GIF cell: the real file (Telegram GIFs are silent mp4) is downloaded, then looped full screen by the host. */
    private func openGifItem(m: Message): Unit {
        if (m.documentId == 0 || this.busyMessageId == m.id) { return }
        let filesDir = getAppFilesDir()
        if (filesDir.isEmpty()) { return }
        let gifDir = filesDir + "/documents"
        try { FileIo.mkdir(gifDir) } catch (_e: Exception) {}
        let isVideo = m.documentMimeType.contains("mp4") || m.documentMimeType.contains("video")
        let path = gifDir + "/gif_${m.documentId}" + (if (isVideo) { ".mp4" } else { this.documentExtension(m, ".gif") })
        if (paneFileExists(path) && paneFileSize(path) >= m.documentSize) {
            this.onOpenGif("file://" + path, isVideo)
            return
        }
        this.busyMessageId = m.id
        let target = m
        let _ = spawn {
            let uri = this.downloadDocumentTo(target, path)
            launch {
                this.busyMessageId = 0
                if (uri.size == 0) {
                    this.onToast("Could not download GIF")
                    return
                }
                this.onOpenGif(uri, isVideo)
            }
        }
    }

    // ─── Formatting ──────────────────────────────────────────────────────────

    private func formatFileSize(bytes: Int64): String {
        if (bytes <= 0) { return "" }
        if (bytes < 1024) { return "${bytes} B" }
        if (bytes < 1048576) { return "${bytes / 1024} KB" }
        let mb10 = bytes * 10 / 1048576
        return "${mb10 / 10}.${mb10 % 10} MB"
    }

    private func formatDuration(sec: Int32): String {
        if (sec <= 0) { return "0:00" }
        let m = sec / 60
        let s = sec % 60
        if (s < 10) { return "${m}:0${s}" }
        return "${m}:${s}"
    }

    private func fileSubtitle(m: Message): String {
        let size = this.formatFileSize(m.documentSize)
        if (size.size > 0 && m.time.size > 0) { return size + "  " + m.time }
        if (size.size > 0) { return size }
        return m.time
    }

    private func fileBadge(m: Message): String {
        let parts = m.documentFileName.split(".")
        if (parts.size > 1) {
            let ext = parts[parts.size - 1].toAsciiUpper()
            if (ext.size <= 4) { return ext }
        }
        return "FILE"
    }

    private func linkTitle(m: Message): String {
        if (m.webPageTitle.size > 0) { return m.webPageTitle }
        if (m.webPageSiteName.size > 0) { return m.webPageSiteName }
        return this.linkUrl(m)
    }

    private func audioTitle(m: Message): String {
        if (m.audioTitle.size > 0) { return m.audioTitle }
        if (m.documentFileName.size > 0) { return m.documentFileName }
        return "Audio"
    }

    private func audioSubtitle(m: Message): String {
        let dur = this.formatDuration(m.audioDuration)
        if (m.audioPerformer.size > 0) { return m.audioPerformer + "  " + dur }
        return dur + "  " + m.time
    }

    // ─── Colours ─────────────────────────────────────────────────────────────

    private func cardColor(): UInt32 {
        return if (this.themed) { this.presentation.cardColor } else { 0xFFFFFFFF }
    }

    private func textColor(): UInt32 {
        return if (this.themed) { this.presentation.textColor } else { 0xFF000000 }
    }

    private func secondaryColor(): UInt32 {
        return if (this.themed) { this.presentation.secondaryTextColor } else { 0xFF8E8E93 }
    }

    private func accentColor(): UInt32 {
        return if (this.themed) { this.presentation.accentColor } else { 0xFF007AFF }
    }

    private func separatorColor(): UInt32 {
        return if (this.themed) { this.presentation.dividerColor } else { 0xFFD0D0D0 }
    }

    /** Selected tab pill and the placeholder behind a thumbnail that has not arrived. */
    private func fillColor(): UInt32 {
        return if (this.themed && this.presentation.isDark) { 0xFF3A3A3C } else { 0xFFE5E5EA }
    }

    /**
     * An unselected pill takes the strip's own colour: a numeric colour without alpha bits is read
     * as opaque, so 0x00000000 would paint the pill black rather than leave it transparent.
     */
    private func pillColor(key: String): UInt32 {
        return if (this.selectedTab == key) { this.fillColor() } else { this.cardColor() }
    }

    // ─── Grid geometry ───────────────────────────────────────────────────────

    /** Square cells, three to a row, across the full pane width. */
    private func cellVp(): Float64 {
        let w = if (this.paneWidthVp > 0.0) { this.paneWidthVp } else { 360.0 }
        return (w - 2.0 * PANE_GRID_GAP) / 3.0
    }

    /** Index of the first item of every grid row. */
    private func rowStarts(count: Int64): Array<Int64> {
        let rows = (count + 2) / 3
        return Array<Int64>(rows, { i => i * 3 })
    }

    private func cellKey(items: ArrayList<Message>, index: Int64): String {
        if (index >= Int64(items.size)) { return "-" }
        let m = items[index]
        return "${m.id}_${this.thumbFor(m).size}_${this.busyMessageId == m.id}"
    }

    private func rowKey(prefix: String, items: ArrayList<Message>, start: Int64): String {
        return "${prefix}_${Int64(this.cellVp())}_${this.cellKey(items, start)}_${this.cellKey(items, start + 1)}_${this.cellKey(items, start + 2)}"
    }

    // ─── build ───────────────────────────────────────────────────────────────

    public func build() {
        Column {
            if (this.ready && this.availableCount() > 0) {
                this.tabStrip()
                if (this.selectedTab == PROFILE_PANE_MEDIA) {
                    this.mediaGrid()
                } else if (this.selectedTab == PROFILE_PANE_FILES) {
                    this.fileList()
                } else if (this.selectedTab == PROFILE_PANE_AUDIO) {
                    this.audioList(this.audioItems, false)
                } else if (this.selectedTab == PROFILE_PANE_VOICE) {
                    this.audioList(this.voiceItems, true)
                } else if (this.selectedTab == PROFILE_PANE_LINKS) {
                    this.linkList()
                } else if (this.selectedTab == PROFILE_PANE_GIFS) {
                    this.gifGrid()
                }
                if (this.loadingMore) {
                    Row {
                        LoadingProgress().width(22).height(22).color(this.secondaryColor())
                    }
                    .width(100.percent)
                    .height(44)
                    .justifyContent(FlexAlign.Center)
                }
            }
        }
        .width(100.percent)
        .onAreaChange({ _: Area, newArea: Area =>
            if (newArea.width.value > 0.0) { this.paneWidthVp = newArea.width.value }
        })
        .onAppear({ => this.ensureLoaded() })
    }

    @Builder
    func tabPill(label: String, key: String) {
        Text(label)
            .fontSize(13)
            .fontWeight(if (this.selectedTab == key) { FontWeight.Medium } else { FontWeight.Normal })
            .fontColor(this.textColor())
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .height(36)
            .borderRadius(18)
            .backgroundColor(this.pillColor(key))
            .onClick({ _ => this.selectTab(key) })
    }

    @Builder
    func tabStrip() {
        Row {
            if (this.hasPane(PROFILE_PANE_MEMBERS)) { this.tabPill(trSource("Members"), PROFILE_PANE_MEMBERS) }
            if (this.hasPane(PROFILE_PANE_MEDIA)) { this.tabPill(trSource("Media"), PROFILE_PANE_MEDIA) }
            if (this.hasPane(PROFILE_PANE_FILES)) { this.tabPill(trSource("Files"), PROFILE_PANE_FILES) }
            if (this.hasPane(PROFILE_PANE_AUDIO)) { this.tabPill(trSource("Audio"), PROFILE_PANE_AUDIO) }
            if (this.hasPane(PROFILE_PANE_VOICE)) { this.tabPill(trSource("Voice"), PROFILE_PANE_VOICE) }
            if (this.hasPane(PROFILE_PANE_LINKS)) { this.tabPill(trSource("Links"), PROFILE_PANE_LINKS) }
            if (this.hasPane(PROFILE_PANE_GIFS)) { this.tabPill(trSource("GIFs"), PROFILE_PANE_GIFS) }
            if (this.hasPane(PROFILE_PANE_GROUPS)) { this.tabPill(trSource("Groups"), PROFILE_PANE_GROUPS) }
        }
        .width(92.percent)
        .padding(4)
        .margin(top: 16, bottom: 12)
        .backgroundColor(this.cardColor())
        .borderRadius(22)
    }

    // ─── Media grid ──────────────────────────────────────────────────────────

    @Builder
    func mediaGrid() {
        Column {
            ForEach(this.rowStarts(Int64(this.mediaItems.size)), itemGeneratorFunc: { start: Int64, _i: Int64 =>
                Row {
                    this.mediaCell(this.mediaItems[start])
                    if (start + 1 < Int64(this.mediaItems.size)) {
                        this.mediaCell(this.mediaItems[start + 1])
                    } else {
                        this.blankCell()
                    }
                    if (start + 2 < Int64(this.mediaItems.size)) {
                        this.mediaCell(this.mediaItems[start + 2])
                    } else {
                        this.blankCell()
                    }
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .margin(top: if (start == 0) { 0.0 } else { PANE_GRID_GAP })
            }, keyGeneratorFunc: { start: Int64, _i: Int64 => this.rowKey("media", this.mediaItems, start) })
        }
        .width(100.percent)
        .backgroundColor(this.cardColor())
    }

    @Builder
    func blankCell() {
        Column {}.width(this.cellVp()).height(this.cellVp())
    }

    @Builder
    func mediaCell(m: Message) {
        Stack(alignContent: Alignment.BottomEnd) {
            if (this.thumbFor(m).size > 0) {
                Image(this.thumbFor(m))
                    .width(100.percent)
                    .height(100.percent)
                    .objectFit(ImageFit.Cover)
            } else {
                Column {}
                    .width(100.percent)
                    .height(100.percent)
                    .backgroundColor(this.fillColor())
            }
            if (!this.isPhoto(m)) {
                Text(this.formatDuration(m.videoDuration))
                    .fontSize(11)
                    .fontColor(0xFFFFFFFF)
                    .padding(left: 5, right: 5, top: 2, bottom: 2)
                    .backgroundColor(0x80000000)
                    .borderRadius(8)
                    .margin(right: 4, bottom: 4)
            }
            if (this.busyMessageId == m.id) {
                Column {
                    LoadingProgress().width(28).height(28).color(0xFFFFFFFF)
                }
                .width(100.percent)
                .height(100.percent)
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
            }
        }
        .width(this.cellVp())
        .height(this.cellVp())
        .clip(true)
        .onClick({ _ => this.openMediaItem(m) })
    }

    // ─── GIF grid ────────────────────────────────────────────────────────────

    @Builder
    func gifGrid() {
        Column {
            ForEach(this.rowStarts(Int64(this.gifItems.size)), itemGeneratorFunc: { start: Int64, _i: Int64 =>
                Row {
                    this.gifCell(this.gifItems[start])
                    if (start + 1 < Int64(this.gifItems.size)) {
                        this.gifCell(this.gifItems[start + 1])
                    } else {
                        this.blankCell()
                    }
                    if (start + 2 < Int64(this.gifItems.size)) {
                        this.gifCell(this.gifItems[start + 2])
                    } else {
                        this.blankCell()
                    }
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .margin(top: if (start == 0) { 0.0 } else { PANE_GRID_GAP })
            }, keyGeneratorFunc: { start: Int64, _i: Int64 => this.rowKey("gif", this.gifItems, start) })
        }
        .width(100.percent)
        .backgroundColor(this.cardColor())
    }

    @Builder
    func gifCell(m: Message) {
        Stack(alignContent: Alignment.Center) {
            if (this.thumbFor(m).size > 0) {
                Image(this.thumbFor(m))
                    .width(100.percent)
                    .height(100.percent)
                    .objectFit(ImageFit.Cover)
            } else {
                Column {}
                    .width(100.percent)
                    .height(100.percent)
                    .backgroundColor(this.fillColor())
            }
            if (this.busyMessageId == m.id) {
                LoadingProgress().width(28).height(28).color(0xFFFFFFFF)
            }
        }
        .width(this.cellVp())
        .height(this.cellVp())
        .clip(true)
        .onClick({ _ => this.openGifItem(m) })
    }

    // ─── Files ───────────────────────────────────────────────────────────────

    @Builder
    func fileList() {
        Column {
            ForEach(this.fileItems.toArray(), itemGeneratorFunc: { m: Message, i: Int64 =>
                Column {
                    if (i > 0) {
                        Divider().color(this.separatorColor()).strokeWidth(0.5).margin(left: 72)
                    }
                    this.fileRow(m)
                }
                .width(100.percent)
            }, keyGeneratorFunc: { m: Message, _i: Int64 => "file_${m.id}_${this.busyMessageId == m.id}" })
        }
        .width(100.percent)
        .backgroundColor(this.cardColor())
    }

    @Builder
    func fileRow(m: Message) {
        Row {
            Column {
                if (this.busyMessageId == m.id) {
                    LoadingProgress().width(24).height(24).color(0xFFFFFFFF)
                } else {
                    Text(this.fileBadge(m))
                        .fontSize(11)
                        .fontColor(0xFFFFFFFF)
                        .fontWeight(FontWeight.Bold)
                }
            }
            .width(44)
            .height(44)
            .backgroundColor(0xFF5AC8FA)
            .borderRadius(8)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .margin(right: 12)

            Column {
                Text(if (m.documentFileName.size > 0) { m.documentFileName } else { "File" })
                    .fontSize(15)
                    .fontColor(this.textColor())
                    .maxLines(1)
                    .textOverflow(TextOverflow.Ellipsis)
                Text(this.fileSubtitle(m))
                    .fontSize(12)
                    .fontColor(this.secondaryColor())
                    .margin(top: 2)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
        }
        .width(100.percent)
        .padding(left: 16, right: 16, top: 10, bottom: 10)
        .onClick({ _ => this.openFileItem(m) })
    }

    // ─── Links ───────────────────────────────────────────────────────────────

    @Builder
    func linkList() {
        Column {
            ForEach(this.linkItems.toArray(), itemGeneratorFunc: { m: Message, i: Int64 =>
                Column {
                    if (i > 0) {
                        Divider().color(this.separatorColor()).strokeWidth(0.5).margin(left: 72)
                    }
                    this.linkRow(m)
                }
                .width(100.percent)
            }, keyGeneratorFunc: { m: Message, _i: Int64 => "link_${m.id}" })
        }
        .width(100.percent)
        .backgroundColor(this.cardColor())
    }

    @Builder
    func linkRow(m: Message) {
        Row {
            Column {
                Text(trSource("URL"))
                    .fontSize(10)
                    .fontColor(0xFFFFFFFF)
                    .fontWeight(FontWeight.Bold)
            }
            .width(44)
            .height(44)
            .backgroundColor(this.accentColor())
            .borderRadius(8)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .margin(right: 12)

            Column {
                Text(this.linkTitle(m))
                    .fontSize(15)
                    .fontColor(this.textColor())
                    .maxLines(2)
                    .textOverflow(TextOverflow.Ellipsis)
                Text(this.linkUrl(m))
                    .fontSize(13)
                    .fontColor(this.accentColor())
                    .margin(top: 2)
                    .maxLines(1)
                    .textOverflow(TextOverflow.Ellipsis)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
        }
        .width(100.percent)
        .padding(left: 16, right: 16, top: 10, bottom: 10)
        .onClick({ _ => this.openLinkItem(m) })
    }

    // ─── Voice / Audio ───────────────────────────────────────────────────────

    @Builder
    func audioList(items: ArrayList<Message>, isVoice: Bool) {
        Column {
            ForEach(items.toArray(), itemGeneratorFunc: { m: Message, i: Int64 =>
                Column {
                    if (i > 0) {
                        Divider().color(this.separatorColor()).strokeWidth(0.5).margin(left: 72)
                    }
                    this.audioRow(m, isVoice)
                }
                .width(100.percent)
            }, keyGeneratorFunc: { m: Message, _i: Int64 =>
                "audio_${isVoice}_${m.id}_${this.busyMessageId == m.id}_${this.playingMessageId == m.id}"
            })
        }
        .width(100.percent)
        .backgroundColor(this.cardColor())
    }

    @Builder
    func audioRow(m: Message, isVoice: Bool) {
        Row {
            Column {
                if (this.busyMessageId == m.id) {
                    LoadingProgress().width(24).height(24).color(0xFFFFFFFF)
                } else if (this.playingMessageId == m.id) {
                    Text("❚❚")
                        .fontSize(13)
                        .fontColor(0xFFFFFFFF)
                        .fontWeight(FontWeight.Bold)
                } else {
                    Text("▶")
                        .fontSize(16)
                        .fontColor(0xFFFFFFFF)
                }
            }
            .width(44)
            .height(44)
            .backgroundColor(this.accentColor())
            .borderRadius(22)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .margin(right: 12)

            Column {
                Text(if (isVoice) { "Voice message" } else { this.audioTitle(m) })
                    .fontSize(15)
                    .fontColor(this.textColor())
                    .maxLines(1)
                    .textOverflow(TextOverflow.Ellipsis)
                Text(if (isVoice) { this.formatDuration(m.audioDuration) + "  " + m.time } else { this.audioSubtitle(m) })
                    .fontSize(12)
                    .fontColor(this.secondaryColor())
                    .margin(top: 2)
                    .maxLines(1)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
        }
        .width(100.percent)
        .padding(left: 16, right: 16, top: 10, bottom: 10)
        .onClick({ _ => this.playAudioItem(m, isVoice) })
    }
}

// ─── File helpers ─────────────────────────────────────────────────────────────

private func paneFileExists(path: String): Bool {
    try { return FileIo.access(path) } catch (_e: Exception) { return false }
}

private func paneFileSize(path: String): Int64 {
    try { return FileIo.stat(path).size } catch (_e: Exception) { return 0 }
}

private func paneWriteFile(path: String, bytes: Array<Byte>): Unit {
    let file = FileIo.open(path, mode: 0o1101)
    FileIo.write(file.fd, bytes)
    FileIo.close(file)
}

/** First http(s):// run in a message text, up to the next whitespace. */
private func paneFirstUrlInText(text: String): String {
    let lower = text.toAsciiLower()
    var start: Int64 = -1
    match (lower.indexOf("https://")) {
        case Some(i) => start = i
        case None =>
            match (lower.indexOf("http://")) {
                case Some(i) => start = i
                case None => ()
            }
    }
    if (start < 0) { return "" }
    let bytes = text.toArray()
    var end = start
    while (end < bytes.size) {
        let c = bytes[end]
        if (c == 32 || c == 10 || c == 13 || c == 9) { break }
        end += 1
    }
    return String.fromUtf8(bytes[start..end])
}
