import { CJHybridComponent } from '@cangjie/cjhybridcomponent';
import { FIXED_LIGHT_PAGE } from '../router/PageColorScope';
import { CustomTransition } from '../router/CustomTransition';
import { publishScanSurface, clearScanSurface, setScanPageVisible } from '../interop/impls/ScanCameraImpl';

// route_map buildFunction for "QrScannerPage": 薄 ArkTS NavDestination 壳，内嵌仓颉页。
// 相机取景 XComponent 垫在仓颉页下方（同 CameraPage）：仓颉页背景透明，扫描框和按钮浮在画面上。
@Builder
export function qrScannerPageBuilder() {
  QrScannerPageShell();
}

@Component
struct QrScannerPageShell {
  // CTL-SHARED-003: push 转场位移/遮罩(由 CustomTransition 驱动)
  @State ctTransX: number = 0;
  @State ctTransY: number = 0;
  @State ctDim: number = 0;
  private ctNavId: string = '';
  // 取景面按 9:16 铺满并居中裁切（相机预览是 16:9，手机屏更长，等比放大后左右各裁掉一点）
  @State camWidth: number = 0;
  @State camHeight: number = 0;
  private xcCtrl: XComponentController = new XComponentController();

  aboutToDisappear(): void {
    clearScanSurface();
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Center }) {
        if (this.camWidth > 0 && this.camHeight > 0) {
          XComponent({
            id: 'qrScanPreviewSurface',
            type: XComponentType.SURFACE,
            controller: this.xcCtrl
          })
            .onLoad(() => {
              publishScanSurface(this.xcCtrl.getXComponentSurfaceId(), this.camWidth, this.camHeight);
            })
            .width(this.camWidth)
            .height(this.camHeight);
        }
      WithTheme(FIXED_LIGHT_PAGE) {
        CJHybridComponent({
          library: 'ohos_app_cangjie_entry',
          component: 'QrScannerPage'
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
      .backgroundColor(Color.Black)
      .clip(true)
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
        // 只在首次拿到尺寸时定下取景面：surface 建好后再改尺寸，预览会被拉伸
        if (this.camWidth > 0) {
          return;
        }
        const w: number = Number(size.width);
        const h: number = Number(size.height);
        if (w > 0 && h > 0) {
          const coverH: number = Math.max(h, w * 16 / 9);
          this.camHeight = coverH;
          this.camWidth = coverH * 9 / 16;
        }
      })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]);
    }
    .hideTitleBar(true)
    // 切到后台或被别的页面盖住时放掉相机，回来再开
    .onShown(() => {
      setScanPageVisible(true);
    })
    .onHidden(() => {
      setScanPageVisible(false);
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
