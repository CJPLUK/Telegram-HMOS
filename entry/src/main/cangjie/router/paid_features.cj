package ohos_app_cangjie_entry.router

import std.collection.HashSet

/**
 * One switch for everything that sells Telegram's paid services: Premium,
 * Business, Stars, gifts, giveaways, boosts and bot invoices.
 *
 * It is off because app stores require digital goods to be sold through the
 * store's own billing, with products registered in the store console. This
 * client has no such products: the Stars and gift screens pass Telegram's
 * product ids to HarmonyOS IAP Kit, which cannot fulfil them, and bot invoices
 * charge a saved card directly. Leaving those reachable would fail review.
 *
 * Off means the screens below cannot be opened and the buttons that lead to
 * them are hidden. It does not change what a paying account can do: Premium
 * status is still read from Telegram and Premium features still work for
 * accounts that have them. No code is removed, so turning this back on, once
 * purchases go through the store's billing, restores the previous behaviour.
 */
public let PAID_FEATURES_ENABLED: Bool = false

// Every registered route whose purpose is to sell, pay for or manage a paid
// product. Keep in step with resources/base/profile/route_map.json when a new
// purchase screen is added.
let PAID_ROUTES = HashSet<String>([
    "PremiumPage", "PremiumDemoPage", "PremiumLimitUpsellPage",
    "PremiumSubscriptionFlowPage", "PremiumTermsPage", "PremiumBusinessPage",
    "PremiumGiftPage", "GiftStorePage", "GiveawaySetupPage",
    "StarsPage", "StarsRevenueStatsPage", "ChannelRevenueStatsPage", "TransactionInfoScreen",
    "BoostStatsPage", "BoostApplyConfirmPage",
    "BotPaymentsPage", "BotReceiptPage", "PaymentMethodPage", "PaymentCardEntryScreen"
])
// AdInfoScreen is deliberately not listed: it is the "what's this?" page of
// channel sponsored messages (Telegram API terms 3.3) and sells nothing. Its
// Premium button is hidden while PAID_FEATURES_ENABLED is off.

/**
 * Whether navigation to this route is refused. The router checks it on every
 * push and replace, which covers all entry points at once, including ones
 * that pass the route name as data (settings search results).
 */
public func isPaidRouteBlocked(route: String): Bool {
    return !PAID_FEATURES_ENABLED && PAID_ROUTES.contains(route)
}
