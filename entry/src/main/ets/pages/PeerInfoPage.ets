import { CJHybridComponent } from '@cangjie/cjhybridcomponent';
import { themedPage } from '../router/PageColorScope';
import { CustomTransition } from '../router/CustomTransition';
import { window } from '@kit.ArkUI';
import { dispatchEvent, registerArkFunc } from 'libohos_app_cangjie_entry.so';

// System back goes to the Cangjie page first (PeerInfoPage.cj registerPeerInfoBackHandler): while a
// viewer opened from a shared-media pane is up it closes the viewer and calls this function back
// synchronously, and the page stays on the stack; otherwise the page is popped as before.
let peerInfoBackHandled: boolean = false;
registerArkFunc('peerInfo.backHandled', (_arg: string, onResult: (r: string) => void): void => {
  peerInfoBackHandled = true;
  onResult('{}');
});

// route_map buildFunction for "PeerInfoPage": 薄 ArkTS NavDestination 壳，内嵌仓颉页。
@Builder
export function peerInfoPageBuilder() {
  PeerInfoPageShell();
}

@Component
struct PeerInfoPageShell {
  // The app's resolved light/dark state; see router/PageColorScope.ets.
  @StorageProp('globalDarkMode') appDark: boolean = false;
  // CTL-SHARED-003: push 转场位移/遮罩(由 CustomTransition 驱动)
  @State ctTransX: number = 0;
  @State ctTransY: number = 0;
  @State ctDim: number = 0;
  private ctNavId: string = '';
  private updateSystemBars(profileMode: boolean): void {
    window.getLastWindow(getContext()).then((mainWindow: window.Window): void => {
      mainWindow.setWindowSystemBarProperties({
        statusBarColor: profileMode ? '#00000000' : '#00000000',
        statusBarContentColor: profileMode ? '#FFFFFFFF' : '#FF000000'
      });
    });
  }

  aboutToAppear(): void {
    this.updateSystemBars(true);
  }

  aboutToDisappear(): void {
    this.updateSystemBars(false);
  }

  build() {
    NavDestination() {
      Stack() {
      WithTheme(themedPage(this.appDark)) {
        CJHybridComponent({
          library: 'ohos_app_cangjie_entry',
          component: 'PeerInfoPage'
        })
          .width('100%')
          .height('100%')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP]);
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
    .onBackPressed((): boolean => {
      peerInfoBackHandled = false;
      dispatchEvent('peerInfoPage.backPressed', '{}');
      return peerInfoBackHandled;
    });
  }
}
