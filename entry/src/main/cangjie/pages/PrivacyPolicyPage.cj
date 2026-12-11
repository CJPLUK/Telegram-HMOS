package ohos_app_cangjie_entry.pages

import ohos_app_cangjie_entry.utils.ScrollEdgeSpring
import kit.ArkUI.*
import ohos.arkui.state_macro_manage.*
import kit.AbilityKit.Want
import kit.PerformanceAnalysisKit.Hilog
import ohos_app_cangjie_entry.app.getSafeAreaBottom
import ohos_app_cangjie_entry.utils.{
    appPrefersChinese,
    APP_NAME_EN, APP_NAME_ZH, APP_TITLE_EN, APP_TITLE_ZH, APP_PUBLISHER_NAME, APP_CONTACT_EMAIL,
    PRIVACY_POLICY_DATE_EN, PRIVACY_POLICY_DATE_ZH
}
import ohos_app_cangjie_entry.services.getGlobalAbilityContext

/**
 * PrivacyPolicyPage — this app's own privacy policy.
 *
 * App stores require every app to show its privacy policy inside the app, and
 * the policy has to describe what this client does, which Telegram's own
 * policy does not: the publisher runs no servers, and every piece of account
 * data goes straight from the device to Telegram. The text is reachable from
 * the first-launch consent prompt in AppRoot and from Settings.
 *
 * The page is shown before login, when no Telegram language pack is loaded,
 * so it carries both languages itself instead of going through trSource. It
 * opens in the device language and can be switched with the tabs.
 *
 * The data and permissions listed here must match AppScope/pac.json5 and the
 * requestPermissions list in module.json5. Update all three together, and
 * raise PRIVACY_POLICY_VERSION in AppBrand.cj when users need to agree again.
 */
@HybridComponentEntry
@Component
public class PrivacyPolicyPage {
    @State var chinese: Bool = appPrefersChinese()

    private func openUrl(url: String): Unit {
        match (getGlobalAbilityContext()) {
            case Some(ctx) =>
                try {
                    ctx.startAbility(Want(action: "ohos.want.action.viewData", uri: url))
                } catch (e: Exception) {
                    Hilog.info(0, "CjTelegram", "[PrivacyPolicyPage] open ${url} failed: ${e}")
                }
            case None =>
                Hilog.info(0, "CjTelegram", "[PrivacyPolicyPage] no ability context for ${url}")
        }
    }

    @Builder
    func buildLanguageTab(label: String, selected: Bool, toChinese: Bool) {
        Column {
            Text(label)
                .fontSize(15)
                .fontWeight(if (selected) { FontWeight.Bold } else { FontWeight.Regular })
                .fontColor(if (selected) { 0x007AFF } else { 0x8E8E93 })
                .textAlign(TextAlign.Center)
                .padding(top: 10, bottom: 10)

            Divider()
                .color(if (selected) { 0x007AFF } else { Color.Transparent })
                .strokeWidth(2)
        }
        .layoutWeight(1)
        .onClick({ evt => this.chinese = toChinese })
    }

    @Builder
    func buildTitle(title: String, updated: String) {
        Text(title)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(0x000000)
            .width(100.percent)
            .padding(left: 16, right: 16, top: 20, bottom: 6)

        Text(updated)
            .fontSize(13)
            .fontColor(0x8E8E93)
            .width(100.percent)
            .padding(left: 16, right: 16, bottom: 12)
    }

    @Builder
    func buildSection(heading: String, body: String) {
        Text(heading)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(0x000000)
            .width(100.percent)
            .padding(left: 16, right: 16, top: 12, bottom: 6)

        Text(body)
            .fontSize(15)
            .lineHeight(23)
            .fontColor(0x3C3C43)
            .width(100.percent)
            .padding(left: 16, right: 16, bottom: 8)
    }

    @Builder
    func buildLink(label: String, url: String) {
        Text(label)
            .fontSize(15)
            .fontColor(0x007AFF)
            .width(100.percent)
            .padding(left: 16, right: 16, top: 6, bottom: 6)
            .onClick({ evt => this.openUrl(url) })
    }

    @Builder
    func buildChinese() {
        this.buildTitle("${APP_TITLE_ZH} 隐私政策", "更新日期：${PRIVACY_POLICY_DATE_ZH}")

        this.buildSection("一、我们是谁",
            "${APP_TITLE_ZH}（以下简称“${APP_NAME_ZH}”或“本应用”）由 ${APP_PUBLISHER_NAME} 开发和发布。本应用是基于 Telegram API 开发的非官方客户端，与 Telegram 官方无隶属关系。你通过本应用使用的账号、消息和联系人等服务由 Telegram 提供。")

        this.buildSection("二、我们不收集你的数据",
            "本应用的开发者不运营任何服务器，也没有接入统计、广告或崩溃上报服务。我们无法看到、也不会收集、保存或出售你的任何个人信息。")

        this.buildSection("三、发送给 Telegram 的数据",
            "为了提供即时通讯功能，本应用会把下列信息从你的设备直接发送到 Telegram 的服务器，由 Telegram 按其隐私政策处理：\n" +
            "· 账号信息：手机号、姓名、用户名、头像和简介；\n" +
            "· 你发送和接收的内容：文字、图片、视频、语音、文件和位置；\n" +
            "· 通讯录：仅在你授予通讯录权限、且“Sync Contacts”（同步联系人）开关处于开启时，上传联系人的姓名和电话号码，用于查找已在使用 Telegram 的联系人。你可以在 Privacy and Security > Data Settings 里关闭该开关，或删除已上传的联系人；\n" +
            "· 设备信息：设备型号、系统版本、应用版本、语言和 IP 地址，用于登录和“活跃会话”展示；\n" +
            "· 推送标识：华为 Push Kit 生成的推送令牌，用于向你推送新消息通知。\n" +
            "· 赞助消息：公开频道中可能显示 Telegram 官方投放的赞助消息。赞助消息显示在屏幕上或被你点击时，本应用按 Telegram API 的要求把这次展示或点击告知 Telegram。本应用的开发者不投放广告，也不从中获得收益。\n" +
            "Telegram 的服务器位于中国大陆以外，上述数据会被传输到境外。")

        this.buildSection("四、保存在你设备上的数据",
            "登录凭证、聊天缓存、下载的媒体文件和应用设置只保存在本应用的私有目录中。卸载本应用或在“设置 > 数据和存储”中清理缓存即可删除。应用锁密码只保存在本机。")

        this.buildSection("五、本应用申请的权限",
            "通知权限在你同意本政策后申请，其余权限只在你使用对应功能时才会申请。拒绝后其他功能不受影响：\n" +
            "· 相机：拍摄照片和视频、视频通话、扫描二维码；\n" +
            "· 麦克风：录制语音和视频消息、语音和视频通话；\n" +
            "· 位置：在聊天中发送位置或实时位置；\n" +
            "· 通讯录（仅读取）：查找已在使用 Telegram 的联系人；\n" +
            "· 通知：提醒你有新消息和来电；\n" +
            "· 生物识别：用指纹或人脸解锁应用锁，识别在系统内完成，本应用拿不到生物特征。\n" +
            "本应用不申请相册权限。发送图片和视频时由系统图片选择器让你挑选，本应用只能拿到你选中的那几项；保存图片和视频到相册时由系统弹窗向你确认。")

        this.buildSection("六、第三方服务",
            "除 Telegram 外，本应用还会用到：\n" +
            "· 华为 Push Kit：下发消息通知；\n" +
            "· 华为 Map Kit、Location Kit：显示地图、搜索附近地点和获取位置；\n" +
            "· 华为 Scan Kit：识别二维码。\n" +
            "这些服务由华为按其隐私声明处理相关数据。你在聊天中打开的链接、机器人和小程序由各自的提供方负责。")

        this.buildSection("七、你的权利",
            "· 查看、更正和导出：在“设置”中查看和修改个人资料；\n" +
            "· 撤回授权：在系统“设置 > 应用 > 权限”中随时关闭任一权限；\n" +
            "· 终止会话：在“设置 > 设备”中退出任一登录设备；\n" +
            "· 删除账号：在“设置 > 隐私与安全”中设置自动删除，或通过 Telegram 官方渠道立即删除账号，账号及其云端数据由 Telegram 删除；\n" +
            "· 撤回对本政策的同意：卸载本应用即可。")

        this.buildSection("八、未成年人",
            "本应用不面向 14 周岁以下的儿童。未成年人应在监护人同意和指导下使用。")

        this.buildSection("九、政策更新",
            "本政策更新后，我们会在应用内再次征求你的同意。")

        this.buildSection("十、联系我们",
            "对本政策有疑问，请联系：${APP_CONTACT_EMAIL}")

        this.buildLink("Telegram 隐私政策：telegram.org/privacy", "https://telegram.org/privacy")
        this.buildLink("Telegram 服务条款：telegram.org/tos", "https://telegram.org/tos")
    }

    @Builder
    func buildEnglish() {
        this.buildTitle("${APP_TITLE_EN} Privacy Policy", "Last updated: ${PRIVACY_POLICY_DATE_EN}")

        this.buildSection("1. Who we are",
            "${APP_TITLE_EN} (\"${APP_NAME_EN}\" or \"the app\") is developed and published by ${APP_PUBLISHER_NAME}. It is an unofficial client built on the Telegram API and is not affiliated with Telegram. The account, messages and contacts you use through the app are services provided by Telegram.")

        this.buildSection("2. We do not collect your data",
            "The developer of the app runs no servers and has not added any analytics, advertising or crash-reporting service. We cannot see your personal information, and we do not collect, store or sell it.")

        this.buildSection("3. Data sent to Telegram",
            "To provide messaging, the app sends the following from your device directly to Telegram's servers, where Telegram handles it under its own privacy policy:\n" +
            "· Account details: phone number, name, username, profile photo and bio;\n" +
            "· What you send and receive: text, photos, videos, voice, files and locations;\n" +
            "· Contacts: names and phone numbers are uploaded only when you have granted the contacts permission and the \"Sync Contacts\" switch is on, to find which of your contacts use Telegram. You can turn the switch off, or delete the uploaded contacts, under Privacy and Security > Data Settings;\n" +
            "· Device details: device model, system version, app version, language and IP address, used for login and shown under Active Sessions;\n" +
            "· Push identifier: the token issued by Huawei Push Kit, used to notify you of new messages.\n" +
            "· Sponsored messages: public channels may show sponsored messages placed by Telegram. When one appears on screen or you tap it, the app tells Telegram so, as the Telegram API requires. The developer of the app places no ads and earns nothing from them.\n" +
            "Telegram's servers are outside the Chinese mainland, so this data is transferred abroad.")

        this.buildSection("4. Data kept on your device",
            "Login credentials, chat caches, downloaded media and settings are stored only in the app's private storage. Uninstalling the app, or clearing the cache under Settings > Data and Storage, deletes them. The app lock passcode never leaves the device.")

        this.buildSection("5. Permissions the app asks for",
            "Notification permission is requested after you accept this policy; every other permission is requested only when you use the feature that needs it. Declining one does not affect the rest of the app:\n" +
            "· Camera: taking photos and videos, video calls, scanning QR codes;\n" +
            "· Microphone: voice and video messages, voice and video calls;\n" +
            "· Location: sending a location or live location in a chat;\n" +
            "· Contacts (read only): finding contacts who use Telegram;\n" +
            "· Notifications: alerting you to new messages and calls;\n" +
            "· Biometrics: unlocking the app lock with fingerprint or face. Recognition happens in the system; the app never receives biometric data.\n" +
            "The app does not ask for access to your photo library. When you send photos or videos, the system photo picker lets you choose them and the app receives only the items you pick; when you save a photo or video to your gallery, the system asks you to confirm.")

        this.buildSection("6. Third-party services",
            "Besides Telegram, the app uses:\n" +
            "· Huawei Push Kit, to deliver notifications;\n" +
            "· Huawei Map Kit and Location Kit, to show maps, search nearby places and get your position;\n" +
            "· Huawei Scan Kit, to read QR codes.\n" +
            "Huawei handles the related data under its own privacy statement. Links, bots and mini apps you open from a chat are the responsibility of their providers.")

        this.buildSection("7. Your rights",
            "· View, correct and export: edit your profile in Settings;\n" +
            "· Withdraw a permission: turn it off at any time in system Settings > Apps > Permissions;\n" +
            "· End a session: sign out any device under Settings > Devices;\n" +
            "· Delete your account: set auto-deletion under Settings > Privacy and Security, or delete it immediately through Telegram's official channels. Telegram deletes the account and its cloud data;\n" +
            "· Withdraw consent to this policy: uninstall the app.")

        this.buildSection("8. Children",
            "The app is not directed at children under 14. Minors should use it with the consent and guidance of a guardian.")

        this.buildSection("9. Changes",
            "When this policy changes, the app will ask for your consent again.")

        this.buildSection("10. Contact",
            "Questions about this policy: ${APP_CONTACT_EMAIL}")

        this.buildLink("Telegram Privacy Policy: telegram.org/privacy", "https://telegram.org/privacy")
        this.buildLink("Telegram Terms of Service: telegram.org/tos", "https://telegram.org/tos")
    }

    public func build() {
        Column {
            Row {
                this.buildLanguageTab("中文", this.chinese, true)
                this.buildLanguageTab("English", !this.chinese, false)
            }
            .width(100.percent)
            .backgroundColor(0xFFFFFF)

            Divider()
                .color(0xE5E5EA)
                .strokeWidth(1)

            Scroll {
                Column {
                    if (this.chinese) {
                        this.buildChinese()
                    } else {
                        this.buildEnglish()
                    }
                }
                .width(100.percent)
                .padding(bottom: 32)
            }
            .springEdges()
            .layoutWeight(1)
            .scrollBar(BarState.Off)
            .backgroundColor(0xFFFFFF)
        }
        .width(100.percent)
        .height(100.percent)
        .backgroundColor(0xFFFFFF)
        .padding(bottom: getSafeAreaBottom())
    }
}
