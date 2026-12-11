// The listeners of one Cangjie → ArkTS overlay channel (emoji grid, sticker grid, attachment
// photo grid, attachment map, attachment location).
//
// A channel is drawn by a page shell, and more than one shell of the same page can be alive:
// chat → profile → another chat leaves two chat pages on the stack, and replacing a page
// creates the new shell before the old one is destroyed. The channel used to keep a single
// listener that every shell overwrote on appear and set to null on disappear, so closing the
// second chat page took the first one's listener with it and its overlays never showed again
// (the attachment sheet opened with an empty Recents grid).
//
// Here every shell adds its own listener and removes only that one. Messages go to the most
// recently added listener still present, which is the shell of the topmost page.
class OverlayListenerEntry<T> {
  token: number;
  listener: T;

  constructor(token: number, listener: T) {
    this.token = token;
    this.listener = listener;
  }
}

export class OverlayListeners<T> {
  private entries: OverlayListenerEntry<T>[] = [];
  private nextToken: number = 1;

  /** Adds a listener; keep the returned token to remove it. */
  add(listener: T): number {
    const token: number = this.nextToken;
    this.nextToken += 1;
    this.entries.push(new OverlayListenerEntry<T>(token, listener));
    return token;
  }

  /** Removes the listener `add` returned this token for; any other listener is untouched. */
  remove(token: number): void {
    this.entries = this.entries.filter((e: OverlayListenerEntry<T>): boolean => e.token !== token);
  }

  /** The listener of the topmost page, or null when no shell is alive. */
  current(): T | null {
    if (this.entries.length === 0) {
      return null;
    }
    return this.entries[this.entries.length - 1].listener;
  }
}
