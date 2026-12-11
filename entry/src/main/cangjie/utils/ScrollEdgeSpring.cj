package ohos_app_cangjie_entry.utils

/**
 * Edge bounce for Scroll and Grid.
 *
 * AppGallery's UX review fails a scrollable control that gives no feedback when it is dragged
 * past its top or bottom. The Cangjie SDK (API 22 and API 26 alike) offers edgeEffect on List
 * only; Scroll and Grid have no such attribute, and the engine default for both is no effect.
 *
 * The engine library the SDK's own components call into (libcj_frontend_ohos.z.so) does export
 * the setters. They work like every other attribute setter of the Cangjie frontend: they apply to
 * the component being built, which is why the methods below must sit in the component's attribute
 * chain. The functions are looked up with dlsym at first use; where the library or a symbol is
 * missing the methods do nothing, and the control behaves as it did before.
 *
 *   void FfiOHOSAceFrameworkScrollEdgeEffect(int32_t edgeEffect, bool alwaysEnabled);
 *   void FfiOHOSAceFrameworkGridEdgeEffect(int32_t edgeEffect, bool alwaysEnabled);
 *
 * edgeEffect 0 is the spring effect in both. alwaysEnabled makes the control bounce, and so
 * take vertical drags, also while its content fits; without it nothing changes for a control
 * that cannot scroll.
 *
 * The methods come through interfaces because a direct extension of a type from another package
 * is not exported; an interface extension is.
 */

import kit.ArkUI.*
import kit.PerformanceAnalysisKit.Hilog
import std.core.LibC as SpringLibC

let EDGE_EFFECT_SPRING: Int32 = 0

class EdgeSpringEngine {
    static var loaded: Bool = false
    static var scrollFn: CFunc<(Int32, Bool) -> Unit> = CFunc<(Int32, Bool) -> Unit>(CPointer<Unit>())
    static var gridFn: CFunc<(Int32, Bool) -> Unit> = CFunc<(Int32, Bool) -> Unit>(CPointer<Unit>())
    static var hasScroll: Bool = false
    static var hasGrid: Bool = false

    private static func lookup(lib: CPointer<Unit>, name: String): CPointer<Unit> {
        let cs = unsafe { SpringLibC.mallocCString(name) }
        let p = unsafe { dlsym(lib, cs) }
        unsafe { SpringLibC.free(cs) }
        return p
    }

    // Components are built on the UI thread only, so the lookup needs no lock.
    static func ensureLoaded(): Unit {
        if (loaded) { return }
        loaded = true
        let cs = unsafe { SpringLibC.mallocCString("libcj_frontend_ohos.z.so") }
        let lib = unsafe { dlopen(cs, 1) }
        unsafe { SpringLibC.free(cs) }
        if (lib.isNull()) {
            Hilog.info(0, "CjTelegram", "[EdgeSpring] engine library not available; edge bounce left at defaults")
            return
        }
        let s = lookup(lib, "FfiOHOSAceFrameworkScrollEdgeEffect")
        if (!s.isNull()) {
            scrollFn = CFunc<(Int32, Bool) -> Unit>(s)
            hasScroll = true
        }
        let g = lookup(lib, "FfiOHOSAceFrameworkGridEdgeEffect")
        if (!g.isNull()) {
            gridFn = CFunc<(Int32, Bool) -> Unit>(g)
            hasGrid = true
        }
        Hilog.info(0, "CjTelegram", "[EdgeSpring] scroll=${hasScroll} grid=${hasGrid}")
    }

    static func applyToScroll(always: Bool): Unit {
        ensureLoaded()
        if (hasScroll) {
            unsafe { scrollFn(EDGE_EFFECT_SPRING, always) }
        }
    }

    static func applyToGrid(): Unit {
        ensureLoaded()
        if (hasGrid) {
            unsafe { gridFn(EDGE_EFFECT_SPRING, false) }
        }
    }
}

public interface ScrollEdgeSpring {
    /**
     * Spring bounce at both ends, also while the content fits. For a Scroll that is a page's
     * body: nothing above it reads vertical drags, so taking them does no harm.
     */
    func springEdges(): Scroll

    /**
     * Spring bounce at both ends only while the content overflows. For horizontal strips and for
     * Scrolls in panels, sheets and overlays, where a drag on fitting content belongs to
     * whatever is behind the Scroll (page swipes, drag-to-dismiss).
     */
    func springEdgesWhenScrollable(): Scroll
}

public interface GridEdgeSpring {
    /** Spring bounce at both ends while the content overflows. */
    func springEdgesWhenScrollable(): Grid
}

extend Scroll <: ScrollEdgeSpring {
    public func springEdges(): Scroll {
        EdgeSpringEngine.applyToScroll(true)
        return this
    }

    public func springEdgesWhenScrollable(): Scroll {
        EdgeSpringEngine.applyToScroll(false)
        return this
    }
}

extend Grid <: GridEdgeSpring {
    public func springEdgesWhenScrollable(): Grid {
        EdgeSpringEngine.applyToGrid()
        return this
    }
}
