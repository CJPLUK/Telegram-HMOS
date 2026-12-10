package ohos_app_cangjie_entry.utils

import ohos.i18n.System as I18nSystem

/**
 * AppBrand — the product's own identity, kept apart from the Telegram service
 * it connects to.
 *
 * This app is an independent client built on the Telegram API. The Telegram
 * API Terms of Service (core.telegram.org/api/terms) require that the app is
 * not titled "Telegram" (2.3), does not use the Telegram logo (2.4) and tells
 * users prominently that it uses the Telegram API (2.2). Everything that names
 * the product or its publisher reads from here, so renaming the app is a
 * change to this file plus the launcher resources in AppScope/.
 *
 * It sits in utils, not app, because services need it (notification titles)
 * and the app package already imports services.
 *
 * Text that names the Telegram service itself ("Telegram account",
 * "Telegram Premium", telegram.org links) is not product branding and stays
 * as it is.
 */

// Short product name, used inside the app (notification titles, lock screen,
// intro).
public let APP_NAME_EN = "Yanjian"
public let APP_NAME_ZH = "雁笺"

// Full title as registered in the store and shown under the launcher icon.
// Keep in step with app_name / EntryAbility_label in the resource string
// tables. Terms 2.3 allow the word "Telegram" in a title only when it is
// directly preceded by "Unofficial", so do not reorder or translate that part.
// The privacy policy names the app by this title because the store compares
// the two.
public let APP_TITLE_EN = "${APP_NAME_EN} · Unofficial Telegram"
public let APP_TITLE_ZH = "${APP_NAME_ZH} · Unofficial Telegram"

// The app's own page in AppGallery, addressed by bundle name (keep in step with
// bundleName in AppScope/app.json5). "Check for updates" opens it with the
// ohos.want.action.appdetail action; updates only ever come from the store.
public let APP_STORE_URI = "store://appgallery.huawei.com/app/detail?id=com.hmcangjie.messenger"

// Publisher shown in the privacy policy. Must match the developer account the
// app is submitted under in the HarmonyOS developer console.
public let APP_PUBLISHER_NAME = "袁昊"
public let APP_CONTACT_EMAIL = "yh961005@gmail.com"

// Version and date of the privacy policy text in pages/PrivacyPolicyPage.cj.
// Raise the version whenever the text changes in a way users must re-accept;
// AppRoot asks again when the stored consent is older.
public let PRIVACY_POLICY_VERSION: Int64 = 1
public let PRIVACY_POLICY_DATE_EN = "December 8, 2026"
public let PRIVACY_POLICY_DATE_ZH = "2026 年 12 月 8 日"

/**
 * Whether the device language is Chinese. Used only by the screens shown
 * before login (consent prompt, privacy policy, API disclosure), where no
 * Telegram language pack is loaded yet.
 */
public func appPrefersChinese(): Bool {
    try {
        return I18nSystem.getAppPreferredLanguage().startsWith("zh")
    } catch (_: Exception) {
        return false
    }
}

public func appDisplayName(): String {
    return if (appPrefersChinese()) { APP_NAME_ZH } else { APP_NAME_EN }
}

/** One-line statement required by Telegram API Terms 2.2. */
public func appTelegramApiDisclosure(): String {
    return if (appPrefersChinese()) {
        "${APP_NAME_ZH} 是基于 Telegram API 开发的非官方客户端，与 Telegram 官方无隶属关系。"
    } else {
        "${APP_NAME_EN} is an unofficial client built on the Telegram API. It is not affiliated with Telegram."
    }
}
