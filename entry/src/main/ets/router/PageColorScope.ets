// Colour mode of the ArkUI subtree a page shell hosts.
//
// Text, TextInput and the other system-drawn parts take their default colours from the colour
// mode, which follows the system. Most Cangjie pages paint fixed light backgrounds, and several
// hundred of their Text nodes carry no fontColor, so with the system in dark mode those texts
// turned white on white. AppGallery's UX review failed the Country page title for it (contrast
// below 3:1).
//
// Every page shell therefore wraps its CJHybridComponent in WithTheme and states which mode the
// page is drawn for:
//   - FIXED_LIGHT_PAGE: the page paints its own light backgrounds whatever the theme.
//   - themedPage(appDark): the page paints from the app's presentation theme, so it follows the
//     app's resolved light/dark state — 'globalDarkMode' in AppStorage, written by the
//     'appearance.systemBars' handler in interop/InteropRegistry.ets on every theme publish — and
//     not the system's, which differs whenever the user picks a theme by hand.
//
// The colour mode is not set application-wide (ApplicationContext.setColorMode) because the app
// would then stop being told the system's mode, which "System" theme and auto night mode read.
//
// A page that becomes theme-aware moves from FIXED_LIGHT_PAGE to themedPage(this.appDark), with
//   @StorageProp('globalDarkMode') appDark: boolean = false;
// in its shell.

export const FIXED_LIGHT_PAGE: WithThemeOptions = { colorMode: ThemeColorMode.LIGHT };

export function themedPage(appDark: boolean): WithThemeOptions {
  return { colorMode: appDark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT };
}
