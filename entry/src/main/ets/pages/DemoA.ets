import { CJHybridComponent } from '@cangjie/cjhybridcomponent';
import { FIXED_LIGHT_PAGE } from '../router/PageColorScope';

// route_map buildFunction for "DemoA": 薄 ArkTS NavDestination 壳，内嵌 cangjie 子包页 DemoA。
@Builder
export function demoABuilder() {
  DemoAShell();
}

@Component
struct DemoAShell {
  build() {
    NavDestination() {
      WithTheme(FIXED_LIGHT_PAGE) {
        CJHybridComponent({
          library: 'ohos_app_cangjie_entry',
          component: 'DemoA'
        })
          .width('100%')
          .height('100%')
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]);
      }
    }
    .title('DemoA');
  }
}
