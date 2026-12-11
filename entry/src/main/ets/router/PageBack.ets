import { common } from '@kit.AbilityKit';
import { dispatchEvent, registerArkFunc } from 'libohos_app_cangjie_entry.so';

// System back (key or edge swipe) for hybrid pages: the Cangjie page gets the first say
// (cangjie/router/page_back.cj). It calls page.backHandled back synchronously, inside the
// dispatch below, when it has dealt with the gesture itself.
let pageBackHandled: boolean = false;
registerArkFunc('page.backHandled', (_arg: string, onResult: (r: string) => void): void => {
  pageBackHandled = true;
  onResult('{}');
});

// True when the Cangjie page registered under `page` consumed the back gesture.
export function cangjieHandlesBack(page: string): boolean {
  pageBackHandled = false;
  dispatchEvent('page.backPressed', page);
  return pageBackHandled;
}

// Back on a page with nothing beneath it: send the app to the background, as the main tab page
// does. Popping the last NavDestination would leave an empty Navigation, a blank screen.
export function leaveAppOnBack(context: Context): void {
  try {
    (context as common.UIAbilityContext).moveAbilityToBackground();
  } catch (e) {
    // The gesture stays consumed either way: the root page must never be popped.
  }
}
