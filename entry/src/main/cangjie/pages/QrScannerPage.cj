/*
 * Copyright (c) 2025 Huawei Device Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 */
package ohos_app_cangjie_entry.pages

import ohos_app_cangjie_entry.core.storage.{PresentationStringsSnapshot, currentPresentationStrings}

import ohos_app_cangjie_entry.core.storage.trSource
import kit.ArkUI.*
import ohos.arkui.state_macro_manage.*
import ohos.arkui.ui_context.*
import std.time.DateTime
import kit.PerformanceAnalysisKit.Hilog
import ohos_app_cangjie_entry.services.*
import ohos_app_cangjie_entry.core.mtproto.*
import ohos_app_cangjie_entry.viewmodels.*
import ohos_app_cangjie_entry.interop.*
import ohos_app_cangjie_entry.router.*
import ohos_app_cangjie_entry.app.{getSafeAreaTop, getSafeAreaBottom, getDeepLinkRouter}

/**
 * QrScannerPage — 相机 QR 码扫描页面 (P2-176)
 *
 * 对应 iOS QrCodeScanScreen（submodules/QrCodeUI/Sources/QrCodeScanScreen.swift）:
 *
 * 相机取景 + 实时识别：@kit.ScanKit customScan（ets/interop/impls/ScanCameraImpl.ets）。
 *   取景画面渲到壳页 ets/pages/QrScannerPage.ets 里垫在本页下方的 XComponent；本页背景透明，
 *   只画扫描框、遮罩和按钮。识别在系统侧完成，结果经 SCAN_CAMERA_NEXT_CODE 逐个取回。
 *   此前用 ohcamera + ImageReceiver 逐帧取 JPEG 再送 ArkTS 解码：屏幕上没有相机画面，
 *   且解码任务按帧率堆到主线程，真机出现过 THREAD_BLOCK_6S。
 *
 * torch 手电筒：customScan.openFlashLight / closeFlashLight（SCAN_CAMERA_TORCH）
 *
 * 其余功能保持不变：
 *   - 从相册扫（Phase 3 反转：callArkAsync(SCAN_PICK_ALBUM) →
 *     photoAccessHelper.PhotoViewPicker + detectBarcode.decode）
 *   - 扫描框 UI + 扫描线往返动画（spawn loop + launch 驱动 @State）
 *   - 扫码结果路由:
 *       tg://login?token=<base64url>     → QR 登录 importLoginToken
 *       https://t.me/joinchat/<hash>     → 加群 checkChatInvite + importChatInvite
 *       https://t.me/+<hash>             → 加群（同上）
 *       https://t.me/+<手机号>           → resolvePhone 后打开会话（没有用户名的个人二维码）
 *       https://t.me/contact/<token>     → importContactToken 后打开会话（限时个人二维码）
 *       https://t.me/<username>          → resolveUsername 后打开会话（替换本页）
 *       其他                             → 忽略，继续扫（内容不上屏、不进日志）
 *
 * 混合迁移改动（recipe §12 Phase 4）：
 *  - @Component → @HybridComponentEntry
 *  - 去掉 @Consume NavPathStack；@Consume isLoggedIn（跨页共享状态）改为本页 @State
 *    （无 @Provide 的 hybrid-embedded 页面无法 @Consume；全局登录态由 services 层持有，
 *    此处仅保留登录成功时的本地副作用赋值）
 *  - build() 根去掉 NavDestination 包裹，只留内容
 *  - pageStack.pop() → routerPop()
 *  - aboutToAppear/aboutToDisappear 有实逻辑 → 移到 ensureLoaded()/cleanup()（.onAppear/.onDisAppear）
 */
@HybridComponentEntry
@Component
public class QrScannerPage {
    @StorageLink["presentationStrings"] var sourceLocalizationPresentation: PresentationStringsSnapshot = currentPresentationStrings()
    @State var isLoggedIn: Bool = false

    // ── 扫描状态 ──
    @State var scanStatus: String = "正在启动相机扫描..."
    @State var scannedResult: String = ""
    @State var isProcessing: Bool = false
    @State var torchOn: Bool = false
    @State var scanLineOffset: Float64 = 0.0
    @State var animRunning: Bool = false
    // 刚处理过的二维码：镜头一直对着同一个码时，几秒内不重复发起登录 / 加群请求
    private var lastCode: String = ""
    private var lastCodeAt: Int64 = 0
    @State var codeResolved: Bool = false
    @State var isScanning: Bool = false
    @State var loaded: Bool = false

    // ── 生命周期 ──

    private func ensureLoaded(): Unit {
        if (this.loaded) { return }
        this.loaded = true
        this.codeResolved = false
        this.isScanning = false
        this.animRunning = true
        this.startScanLineAnimation()
        this.startCameraScan()
    }

    private func cleanup(): Unit {
        this.animRunning = false
        this.isScanning = false
        // 壳页销毁时也会释放相机；这里先停，返回转场期间就不再占用
        callArk(SCAN_CAMERA_STOP, "{}")
    }

    // ── 扫描线动画（spawn loop + launch 更新 @State）──

    private func startScanLineAnimation(): Unit {
        spawn {
            var going = true
            var pos: Float64 = 0.0
            while (this.animRunning) {
                if (going) {
                    pos = pos + 2.0
                    if (pos >= 220.0) { going = false }
                } else {
                    pos = pos - 2.0
                    if (pos <= 0.0) { going = true }
                }
                let curPos = pos
                launch {
                    this.scanLineOffset = curPos
                }
                sleep(Duration.millisecond * 8)
            }
        }
    }

    // ── 相机扫描（取景和识别都在 ArkTS 侧的 customScan，见文件头）──

    // 相机权限门放在本页：Devices 页进来前已经问过，但 Contacts 页和“我的二维码”页
    // 直接 push 本页，首次使用时相机权限尚未授予，相机必然打不开。
    // 已授权时 checkAccess 直接放行，不会对 Devices 入口重复弹窗。
    private func startCameraScan(): Unit {
        let svc = getDeviceAccessService()
        match (svc.checkAccess(DeviceAccessType.Camera)) {
            case DeviceAccessStatus.Authorized => this.openCameraAndScan()
            case _ =>
                svc.requestAccess(DeviceAccessType.Camera, { granted: Bool =>
                    launch {
                        if (granted) {
                            this.openCameraAndScan()
                        } else {
                            Hilog.info(0, "CjTelegram", "[QrScannerPage] camera permission not granted")
                            this.scanStatus = "未获得相机权限，可从相册选择二维码图片"
                            this.isScanning = false
                            this.showCameraAccessDeniedAlert()
                        }
                    }
                })
        }
    }

    // 与 DevicesPage.showCameraAccessDeniedAlert 同文案同按钮（对位源侧 AccessDenied.QrCamera）。
    private func showCameraAccessDeniedAlert(): Unit {
        let notNowBtn = AlertDialogButtonOptions(value: "Not Now", action: { => () })
        let settingsBtn = AlertDialogButtonOptions(
            value: "Settings",
            action: { => getDeviceAccessService().openSystemSettings() }
        )
        this.getUIContext().showAlertDialog(AlertDialogParamWithOptions(
            title: "Please Allow Access",
            message: "The app needs access to your camera to scan QR codes.\n\nOpen your device's Settings > Privacy > Camera and turn it on for this app.",
            autoCancel: true,
            buttons: [notNowBtn, settingsBtn],
            buttonDirection: DialogButtonDirection.Horizontal,
            textStyle: WordBreak.BreakWord
        ))
    }

    private func openCameraAndScan(): Unit {
        this.scanStatus = "正在启动相机..."
        this.isScanning = true
        callArkAsync(SCAN_CAMERA_START, "{}", { res =>
            let ok = jsonBoolFieldQr(res, "ok")
            launch {
                if (ok) {
                    this.scanStatus = "请将 QR 码对准扫描框"
                    this.waitForNextCode()
                } else if (this.isScanning) {
                    Hilog.warn(0, "CjTelegram", "[QrScannerPage] camera start failed: ${res}")
                    this.scanStatus = "相机启动失败，请检查权限后重试"
                    this.isScanning = false
                }
            }
        })
    }

    // 取下一个识别结果。回复是纯文本："ok\n<二维码内容>"，或 "stopped"（相机已停）。
    private func waitForNextCode(): Unit {
        callArkAsync(SCAN_CAMERA_NEXT_CODE, "{}", { res =>
            if (!res.startsWith("ok\n")) { return }
            let code = res[3..res.size]
            launch { this.onCameraCode(code) }
        })
    }

    private func onCameraCode(code: String): Unit {
        if (!this.isScanning) { return }
        let now = DateTime.now().toUnixTimeStamp().toSeconds()
        let repeated = code == this.lastCode && now - this.lastCodeAt < 8
        if (code.size > 0 && !repeated && !this.codeResolved && !this.isProcessing) {
            this.lastCode = code
            this.lastCodeAt = now
            this.scannedResult = code
            let codeVal = code
            spawn { this.handleScannedCode(codeVal) }
        }
        this.resumeScanLater()
    }

    // 隔一会儿再接着扫。登录 / 加群请求进行中先等：成功会离开本页，失败后 codeResolved 复位再继续。
    private func resumeScanLater(): Unit {
        spawn {
            sleep(Duration.millisecond * 1200)
            var waited: Int64 = 0
            while (this.isScanning && (this.isProcessing || this.codeResolved) && waited < 200) {
                sleep(Duration.millisecond * 300)
                waited = waited + 1
            }
            launch {
                if (this.isScanning && !this.isProcessing && !this.codeResolved) {
                    this.waitForNextCode()
                }
            }
        }
    }

    // ── torch（手电筒）── customScan.openFlashLight / closeFlashLight ──
    // 相机没在运行时 ArkTS 侧回 ok=false，按钮状态不变。

    private func toggleTorch(): Unit {
        let want = !this.torchOn
        callArkAsync(SCAN_CAMERA_TORCH, "{\"on\":${want}}", { res =>
            if (jsonBoolFieldQr(res, "ok")) {
                let on = jsonBoolFieldQr(res, "on")
                launch { this.torchOn = on }
            } else {
                Hilog.warn(0, "CjTelegram", "[QrScannerPage] toggleTorch failed (camera not running)")
            }
        })
    }

    // ── 从相册扫（Phase 3 反转：@kit.MediaLibraryKit photoAccessHelper + @kit.ScanKit detectBarcode）──
    // 反转链路: callArkAsync(SCAN_PICK_ALBUM, {}) → ScanDecodeImpl.ets
    //   → PhotoViewPicker.select(image) → detectBarcode.decode(pickedUri) → originalValue。
    // ArkTS 侧一次往返完成「选图 + 解码」；result.status 区分 decoded/empty/cancelled/error。
    private func pickFromAlbumAndScan(): Unit {
        callArkAsync(SCAN_PICK_ALBUM, "{}", { res =>
            let ok = jsonBoolFieldQr(res, "ok")
            let status = jsonStringFieldQr(res, "status")
            if (!ok) {
                Hilog.warn(0, "CjTelegram", "[QrScannerPage] pickFromAlbumAndScan failed status=${status}")
                launch { this.scanStatus = "相册访问失败，请检查权限" }
                return
            }
            if (status == "cancelled") {
                launch { this.scanStatus = "未选择图片" }
            } else if (status == "empty") {
                launch { this.scanStatus = "未能从图片识别 QR 码" }
            } else if (status == "decoded") {
                let code = jsonStringFieldQr(res, "code")
                if (code.size > 0) {
                    let codeVal = code
                    launch { this.scannedResult = codeVal }
                    spawn { this.handleScannedCode(codeVal) }
                } else {
                    launch { this.scanStatus = "未能从图片识别 QR 码" }
                }
            } else {
                launch { this.scanStatus = "图片 QR 识别失败" }
            }
        })
    }

    // ── 扫码结果路由（对应 iOS resolveCode + openResolved）──

    private func handleScannedCode(code: String): Unit {
        if (this.codeResolved) { return }
        // 只记长度：登录二维码的内容就是登录 token，不能进日志
        Hilog.info(0, "CjTelegram", "[QrScannerPage] handleScannedCode, length=${code.size}")
        let lower = code.toAsciiLower()

        if (lower.startsWith("tg://login?token=") || lower.startsWith("tg://login/?token=")) {
            launch { this.codeResolved = true }
            this.doQrLogin(code)
        } else if (lower.startsWith("https://t.me/joinchat/") || lower.startsWith("http://t.me/joinchat/")) {
            launch { this.codeResolved = true }
            this.doJoinChatInvite(extractJoinChatHash(code))
        } else if (lower.startsWith("https://t.me/+") || lower.startsWith("http://t.me/+")) {
            launch { this.codeResolved = true }
            // t.me/+ 后面全是数字的是手机号（没有用户名的个人二维码），否则才是邀请链接。
            // 对位 iOS UrlHandling.parseInternalUrl 的同一判定。
            let rest = extractPlusHash(code)
            if (isPhoneDigits(rest)) {
                this.doOpenPhoneLink(rest)
            } else {
                this.doJoinChatInvite(rest)
            }
        } else if (lower.startsWith("https://t.me/contact/") || lower.startsWith("http://t.me/contact/") ||
            lower.startsWith("tg://contact?token=")) {
            launch { this.codeResolved = true }
            this.doOpenContactToken(extractContactToken(code))
        } else if (lower.startsWith("https://t.me/") || lower.startsWith("http://t.me/") ||
            lower.startsWith("tg://resolve")) {
            launch { this.codeResolved = true }
            this.doOpenPeerLink(code)
        }
        // 其余内容不是 Telegram 链接：不处理，继续扫。
    }

    // t.me/<username>（个人 / 群组 / 频道二维码）→ 解析后打开会话，替换掉本页。
    // 与 MainTabPage 处理外部 deeplink 的写法一致。
    private func doOpenPeerLink(code: String): Unit {
        let username = getDeepLinkRouter().extractUsername(code)
        if (username.size == 0) {
            launch {
                this.scanStatus = "无法识别的链接"
                this.isProcessing = false
                this.codeResolved = false
            }
            return
        }
        launch {
            this.isProcessing = true
            this.scanStatus = "正在打开..."
        }
        spawn {
            let peerOpt = getResolveService().resolvePeerByName(username)
            launch { this.openResolvedPeer(peerOpt, username) }
        }
    }

    // t.me/+<手机号> → contacts.resolvePhone 后打开会话。
    private func doOpenPhoneLink(phone: String): Unit {
        launch {
            this.isProcessing = true
            this.scanStatus = "正在打开..."
        }
        spawn {
            let peerOpt = getResolveService().resolvePeerByPhone(phone)
            launch { this.openResolvedPeer(peerOpt, "") }
        }
    }

    // t.me/contact/<token>（限时个人二维码）→ contacts.importContactToken 后打开会话。
    private func doOpenContactToken(token: String): Unit {
        if (token.size == 0) {
            launch {
                this.scanStatus = "无法识别的链接"
                this.isProcessing = false
                this.codeResolved = false
            }
            return
        }
        launch {
            this.isProcessing = true
            this.scanStatus = "正在打开..."
        }
        spawn {
            let peerOpt = getResolveService().resolvePeerByContactToken(token)
            launch {
                match (peerOpt) {
                    case Some(_) => this.openResolvedPeer(peerOpt, "")
                    case None =>
                        this.isProcessing = false
                        this.scanStatus = "二维码已过期，请让对方重新出示"
                        this.codeResolved = false
                }
            }
        }
    }

    // 在 UI 线程调用。扫到自己的二维码时打开 Saved Messages（iOS 同样如此：与自己的会话就是它）。
    private func openResolvedPeer(peerOpt: Option<ResolvedPeer>, username: String): Unit {
        this.isProcessing = false
        match (peerOpt) {
            case Some(peer) =>
                let isSelf = peer.peerType == "user" && peer.peerId == getCurrentUserId()
                let title = if (isSelf) {
                    savedMessagesChatTitle()
                } else if (peer.displayName.size > 0) {
                    peer.displayName
                } else {
                    username
                }
                setSelectedChat(peer.peerId, title, peer.peerType)
                setSelectedChatDraft("")
                setSelectedChatUsername(if (username.size > 0) { username } else { peer.username })
                setSelectedChatBotStartPayload("")
                this.isScanning = false
                routerReplaceTop("ChatRoomPage", title)
            case None =>
                this.scanStatus = "未找到该用户"
                this.codeResolved = false
        }
    }

    private func doQrLogin(code: String): Unit {
        launch {
            this.isProcessing = true
            this.scanStatus = "正在处理登录 Token..."
        }
        let tokenStr = extractTokenFromUrl(code)
        if (tokenStr.size == 0) {
            launch {
                this.scanStatus = "Token 格式无效"
                this.isProcessing = false
                this.codeResolved = false
            }
            return
        }
        let tokenBytes = Base64.decodeBase64Url(tokenStr)
        if (tokenBytes.size == 0) {
            launch {
                this.scanStatus = "Token 解码失败"
                this.isProcessing = false
                this.codeResolved = false
            }
            return
        }
        spawn {
            let authService = getRealAuthService()
            authService.setCallback(AuthViewModelCallback(viewModel: getAuthViewModel()))
            var resp = authService.importLoginToken(tokenBytes)
            if (resp.kind == "migrateTo") {
                resp = authService.importLoginToken(resp.token)
            }
            if (resp.kind == "success") {
                match (resp.authorization) {
                    case Some(user) =>
                        authService.completeQrLogin(user)
                        launch {
                            // 混合迁移 auth-flow：写 app 级单例 SSOT + routerReplace 进主 tab
                            getAuthViewModel().isLoggedIn = true
                            this.isLoggedIn = true
                            this.isProcessing = false
                            this.scanStatus = "登录成功"
                            routerReplace("MainTabPage", "{}")
                        }
                    case None =>
                        launch {
                            this.scanStatus = "登录失败，请重试"
                            this.isProcessing = false
                            this.codeResolved = false
                        }
                }
            } else {
                launch {
                    this.scanStatus = "登录失败，请重试"
                    this.isProcessing = false
                    this.codeResolved = false
                }
            }
        }
    }

    private func doJoinChatInvite(hash: String): Unit {
        if (hash.size == 0) {
            launch {
                this.scanStatus = "邀请链接格式无效"
                this.isProcessing = false
                this.codeResolved = false
            }
            return
        }
        launch {
            this.isProcessing = true
            this.scanStatus = "正在验证群组邀请..."
        }
        spawn {
            let joinSvc = getJoinLinkPreviewService()
            let checkInfo = joinSvc.checkChatInvite(hash)
            if (checkInfo.invalidHash) {
                launch {
                    this.scanStatus = "邀请链接无效或已过期"
                    this.isProcessing = false
                    this.codeResolved = false
                }
                return
            }
            if (checkInfo.alreadyJoined) {
                launch {
                    this.scanStatus = "你已经是该群组成员"
                    this.isProcessing = false
                    routerPop()
                }
                return
            }
            let joinOk = joinSvc.importChatInvite(hash)
            launch {
                this.isProcessing = false
                if (joinOk) {
                    this.scanStatus = "已成功加入: ${checkInfo.title}"
                    routerPop()
                } else {
                    this.scanStatus = "加入群组失败，请重试"
                    this.codeResolved = false
                }
            }
        }
    }

    // ── @Builder 子构建器（无 let/var，仅 UI 表达式和方法调用）──

    @Builder
    func buildScanFrame() {
        Stack(alignContent: Alignment.Center) {
            Column {}
                .width(240)
                .height(240)
                .borderRadius(16)
                .border(width: 3, color: 0xFFFFFF)
                .opacity(0.6)

            Column {}
                .width(236)
                .height(3)
                .backgroundColor(0x317AFF)
                .opacity(0.85)
                // Stack 居中对齐，偏移以中心为原点：0..220 映射到框内 -110..110
                .offset(x: 0, y: Int64(this.scanLineOffset) - 110)
        }
        .width(240)
        .height(240)
    }

    @Builder
    func buildStatusRow() {
        Column {
            if (this.isProcessing) {
                LoadingProgress()
                    .width(32)
                    .height(32)
                    .color(0xFFFFFF)
                    .margin(bottom: 8)
            }
            Text(this.scanStatus)
                .fontSize(14)
                .fontColor(0xFFFFFF)
                .textAlign(TextAlign.Center)
                .maxLines(3)
                .padding(left: 24, right: 24)
        }
        .alignItems(HorizontalAlign.Center)
        .justifyContent(FlexAlign.Center)
    }

    @Builder
    func buildControlRow() {
        Row {
            Column {
                Text(if (this.torchOn) { "关闭手电筒" } else { "手电筒" })
                    .fontSize(13)
                    .fontColor(0xFFFFFF)
                    .textAlign(TextAlign.Center)
            }
            .width(90)
            .height(56)
            .borderRadius(28)
            .backgroundColor(if (this.torchOn) { 0xFFCC00 } else { 0x444444 })
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .margin(left: 16, right: 16)
            .onClick({ _ => this.toggleTorch() })

            Column {
                Text("从相册扫")
                    .fontSize(13)
                    .fontColor(0xFFFFFF)
                    .textAlign(TextAlign.Center)
            }
            .width(90)
            .height(56)
            .borderRadius(28)
            .backgroundColor(0x444444)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .margin(left: 16, right: 16)
            .onClick({ _ => this.pickFromAlbumAndScan() })
        }
        .justifyContent(FlexAlign.Center)
        .width(100.percent)
        .padding(top: 24, bottom: 32)
    }

    // 扫描框以外压暗，框内透出相机画面。上沿高度 = 状态栏 + 标题行 60 + 间隔 40，与 build() 里的排布一致。
    @Builder
    func buildDimMask() {
        Column {
            Column {}
                .width(100.percent)
                .height(getSafeAreaTop() + 100.0)
                .backgroundColor(0x99000000)
            Row {
                Column {}.layoutWeight(1).height(240).backgroundColor(0x99000000)
                Column {}.width(240).height(240)
                Column {}.layoutWeight(1).height(240).backgroundColor(0x99000000)
            }
            .width(100.percent)
            .height(240)
            Column {}
                .width(100.percent)
                .layoutWeight(1)
                .backgroundColor(0x99000000)
        }
        .width(100.percent)
        .height(100.percent)
    }

    func build() {
      Stack(alignContent: Alignment.Top) {
        this.buildDimMask()
        Column {
            Row {
                Button(trSource("Back"))
                    .width(60)
                    .height(36)
                    // 默认的左右内边距会把 60 宽里的文字挤成 "B..."
                    .padding(left: 0, right: 0)
                    .borderRadius(18)
                    .backgroundColor(0x555555)
                    .fontColor(0xFFFFFF)
                    .fontSize(14)
                    .onClick({ _ =>
                        this.animRunning = false
                        this.isScanning = false
                        routerPop()
                    })
                Blank()
                Text(trSource("Scan QR Code"))
                    .fontSize(17)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(0xFFFFFF)
                Blank()
                Column {}.width(60)
            }
            .width(100.percent)
            .height(60)
            .padding(top: 16, left: 16, right: 16, bottom: 8)
            .alignItems(VerticalAlign.Center)

            Column {}.height(40)

            this.buildScanFrame()

            Column {}.height(32)

            this.buildStatusRow()

            Blank()

            this.buildControlRow()
        }
        .width(100.percent)
        .height(100.percent)
        .alignItems(HorizontalAlign.Center)
        // 壳层 ets/pages/QrScannerPage.ets 用 expandSafeArea 铺满全屏，内容要自己避开
        // 状态栏和底部手势条，否则返回按钮会画进状态栏。
        .padding(top: getSafeAreaTop(), bottom: getSafeAreaBottom())
      }
      // 不设背景色：相机取景画面在壳页里，垫在本页下方
      .width(100.percent)
      .height(100.percent)
      .onAppear({ => this.ensureLoaded() })
      .onDisAppear({ => this.cleanup() })
    }
}

// ── 辅助函数（包级私有）──

private func extractTokenFromUrl(url: String): String {
    let parts = url.split("token=")
    if (parts.size >= 2) {
        let tokenPart = parts[1]
        let endParts = tokenPart.split("&")
        return endParts[0]
    }
    return ""
}

private func extractJoinChatHash(url: String): String {
    let prefix1 = "https://t.me/joinchat/"
    let prefix2 = "http://t.me/joinchat/"
    if (url.startsWith(prefix1)) {
        return url[prefix1.size..]
    }
    if (url.startsWith(prefix2)) {
        return url[prefix2.size..]
    }
    return ""
}

// https://t.me/contact/<token>[?…] 或 tg://contact?token=<token>[&…] → token（大小写保持原样）
private func extractContactToken(url: String): String {
    var rest = ""
    for (prefix in ["https://t.me/contact/", "http://t.me/contact/", "tg://contact?token="]) {
        if (url.size > prefix.size && url[0..prefix.size].toAsciiLower() == prefix) {
            rest = url[prefix.size..url.size]
        }
    }
    for (stop in ["?", "&", "/", "#"]) {
        match (rest.indexOf(stop)) {
            case Some(i) => rest = rest[0..i]
            case None => ()
        }
    }
    return rest
}

private func isPhoneDigits(s: String): Bool {
    if (s.size == 0) { return false }
    for (b in s) {
        if (b < b'0' || b > b'9') { return false }
    }
    return true
}

private func extractPlusHash(url: String): String {
    let prefix1 = "https://t.me/+"
    let prefix2 = "http://t.me/+"
    if (url.startsWith(prefix1)) {
        return url[prefix1.size..]
    }
    if (url.startsWith(prefix2)) {
        return url[prefix2.size..]
    }
    return ""
}

// ── 轻量 JSON 读取 / 转义（仅解析 interop 回传的扁平 result 对象）──

private func jsonBoolFieldQr(json: String, key: String): Bool {
    let needle = "\"${key}\""
    match (json.indexOf(needle)) {
        case Some(i) =>
            let rest = json[(i + needle.size)..json.size]
            match (rest.indexOf("true")) {
                case Some(t) =>
                    match (rest.indexOf("false")) {
                        case Some(f) => return t < f
                        case None => return true
                    }
                case None => return false
            }
        case None => return false
    }
}

private func jsonStringFieldQr(json: String, key: String): String {
    let needle = "\"${key}\""
    match (json.indexOf(needle)) {
        case Some(i) =>
            let afterKey = json[(i + needle.size)..json.size]
            match (afterKey.indexOf("\"")) {
                case Some(q1) =>
                    let valStart = afterKey[(q1 + 1)..afterKey.size]
                    match (valStart.indexOf("\"")) {
                        case Some(q2) => return valStart[0..q2]
                        case None => return ""
                    }
                case None => return ""
            }
        case None => return ""
    }
}

private func jsonEscapeQr(s: String): String {
    var result = ""
    for (ch in s.runes()) {
        if (ch == r'"') {
            result += "\\\""
        } else if (ch == r'\\') {
            result += "\\\\"
        } else {
            result += ch.toString()
        }
    }
    return result
}
