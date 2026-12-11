package ohos_app_cangjie_entry.router

import ohos_app_cangjie_entry.interop.{subscribe, callArk}
import std.collection.HashMap

// System back (key or edge swipe) for a hybrid page that needs a say in it.
//
// The page's ArkTS shell calls cangjieHandlesBack(page) from NavDestination.onBackPressed
// (ets/router/PageBack.ets). That dispatches PAGE_BACK_EVENT synchronously with the page name;
// the handler registered here for that page runs, and when it returns true this side calls
// PAGE_BACK_HANDLED back, still inside the same dispatch, so the shell knows the page has dealt
// with the gesture and must not be popped. With no handler, or a handler returning false, the
// shell falls back to its own default (pop, or leaving the app on a root page).
//
// A page registers in onAppear and unregisters in onDisAppear with the generation it was given,
// so a page that is torn down late cannot remove the handler of the instance that replaced it.

private let PAGE_BACK_EVENT: String = "page.backPressed"
private let PAGE_BACK_HANDLED: String = "page.backHandled"

private var g_pageBackSubscribed: Bool = false
private var g_pageBackGeneration: Int64 = 0
private let g_pageBackHandlers = HashMap<String, (Int64, () -> Bool)>()

public func registerPageBackHandler(page: String, handler: () -> Bool): Int64 {
    if (!g_pageBackSubscribed) {
        g_pageBackSubscribed = true
        subscribe(PAGE_BACK_EVENT, { pageName: String =>
            match (g_pageBackHandlers.get(pageName)) {
                case Some((_, h)) => if (h()) { callArk(PAGE_BACK_HANDLED, "{}") }
                case None => ()
            }
        })
    }
    g_pageBackGeneration += 1
    g_pageBackHandlers[page] = (g_pageBackGeneration, handler)
    return g_pageBackGeneration
}

public func unregisterPageBackHandler(page: String, generation: Int64): Unit {
    match (g_pageBackHandlers.get(page)) {
        case Some((current, _)) => if (generation != 0 && current == generation) { g_pageBackHandlers.remove(page) }
        case None => ()
    }
}
