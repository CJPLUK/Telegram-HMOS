import { CJHybridComponent } from '@cangjie/cjhybridcomponent';
import { themedPage } from '../router/PageColorScope';
import { CustomTransition } from '../router/CustomTransition';

@Builder
export function themeAccentColorPickerPageBuilder() {
  ThemeAccentColorPickerPageShell();
}

@Component
struct ThemeAccentColorPickerPageShell {
  // The app's resolved light/dark state; see router/PageColorScope.ets.
  @StorageProp('globalDarkMode') appDark: boolean = false;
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
            component: 'ThemeAccentColorPickerPage'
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
    .onDisAppear(() => CustomTransition.unregister(this.ctNavId));
  }
}
