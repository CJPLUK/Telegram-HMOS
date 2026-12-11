import { CJHybridComponent } from '@cangjie/cjhybridcomponent';
import { themedPage } from '../router/PageColorScope';
import { CustomTransition } from '../router/CustomTransition';
import { dispatchEvent } from 'libohos_app_cangjie_entry.so';

const AUTODOWNLOAD_CONNECTION_TYPE_SHOWN_EVENT = 'settings.autodownloadConnectionType.shown';

// route_map buildFunction for "AutodownloadConnectionTypePage": 薄 ArkTS NavDestination 壳，
// 内嵌仓颉页 (TC-0427 FIX-2 step 5). Shape copied from AutoNightSettingsPage.ets per
// diag-suite_settings_data_storage-TC-0427.md 修法方向 point 5.
@Builder
export function autodownloadConnectionTypePageBuilder() {
  AutodownloadConnectionTypePageShell();
}

@Component
struct AutodownloadConnectionTypePageShell {
  // The app's resolved light/dark state; see router/PageColorScope.ets.
  @StorageProp('globalDarkMode') appDark: boolean = false;
  // CTL-SHARED-003: push 转场位移/遮罩(由 CustomTransition 驱动)
  @State ctTransX: number = 0;
  @State ctTransY: number = 0;
  @State ctDim: number = 0;
  private ctNavId: string = '';
  build() {
    NavDestination() {
      Stack() {
      WithTheme(themedPage(this.appDark)) {
        CJHybridComponent({
          library: 'ohos_app_cangjie_entry',
          component: 'AutodownloadConnectionTypePage'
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
    })
    .onShown((_reason: VisibilityChangeReason) => {
      dispatchEvent(AUTODOWNLOAD_CONNECTION_TYPE_SHOWN_EVENT, '{}');
    });
  }
}
