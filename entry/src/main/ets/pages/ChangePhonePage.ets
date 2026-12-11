import { CJHybridComponent } from '@cangjie/cjhybridcomponent';
import { FIXED_LIGHT_PAGE } from '../router/PageColorScope';
import { CustomTransition } from '../router/CustomTransition';
import { cangjieHandlesBack } from '../router/PageBack';

// route_map buildFunction for "ChangePhonePage": 薄 ArkTS NavDestination 壳，内嵌仓颉页。
@Builder
export function changePhonePageBuilder() {
  ChangePhonePageShell();
}

@Component
struct ChangePhonePageShell {
  // CTL-SHARED-003: push 转场位移/遮罩(由 CustomTransition 驱动)
  @State ctTransX: number = 0;
  @State ctTransY: number = 0;
  @State ctDim: number = 0;
  private ctNavId: string = '';
  build() {
    NavDestination() {
      Stack() {
      WithTheme(FIXED_LIGHT_PAGE) {
        CJHybridComponent({
          library: 'ohos_app_cangjie_entry',
          component: 'ChangePhonePage'
        })
          .width('100%')
          .height('100%');
      }
        if (this.ctDim > 0.001) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(Color.Black)
            .opacity(this.ctDim);
        }
      }
      .width('100%')
      .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]);
    }
    .hideTitleBar(true)
    // System back used to be swallowed here outright, mirroring iOS where this screen has no
    // interactive pop. On HarmonyOS that left the edge swipe with no effect, which AppGallery's
    // compatibility review rejects. It now does what the page's own "Back" button does: the
    // Cangjie page (ChangePhonePage.cj handleSystemBack) closes the confirmation dialog or steps
    // back from the code step, and otherwise the page is popped as usual.
    .onBackPressed((): boolean => {
      return cangjieHandlesBack('ChangePhonePage');
    })
    .translate({ x: `${this.ctTransX}%`, y: `${this.ctTransY}%` })
    .onReady((ctx: NavDestinationContext) => {
      this.ctNavId = ctx.navDestinationId ?? '';
      CustomTransition.register(this.ctNavId, (x: number, y: number, d: number) => {
        this.ctTransX = x;
        this.ctTransY = y;
        this.ctDim = d;
      });
    })
    .onDisAppear(() => {
      CustomTransition.unregister(this.ctNavId);
    });
  }
}
