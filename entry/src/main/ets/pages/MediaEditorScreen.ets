import { CJHybridComponent } from '@cangjie/cjhybridcomponent';
import { FIXED_LIGHT_PAGE } from '../router/PageColorScope';
import { CustomTransition } from '../router/CustomTransition';
import { dispatchEvent } from 'libohos_app_cangjie_entry.so';

const MEDIA_EDITOR_SHOWN_EVENT = 'settings.mediaEditor.shown';

// route_map buildFunction for "MediaEditorScreen": 薄 ArkTS NavDestination 壳，内嵌仓颉页。
@Builder
export function mediaEditorScreenBuilder() {
  MediaEditorScreenShell();
}

@Component
struct MediaEditorScreenShell {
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
          component: 'MediaEditorScreen'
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
      dispatchEvent(MEDIA_EDITOR_SHOWN_EVENT, '{}');
    });
  }
}
