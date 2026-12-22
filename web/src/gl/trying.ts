// v4.9: programs are not made ahead after a visit in which making them ended the page.

const TRYING = "exolens-gl-trying";

type Store = Pick<Storage, "getItem" | "setItem" | "removeItem"> | null;

export interface Trying {
  /** Whether to make programs ahead in this visit. A page that dies while it does so (a phone short of
      memory) leaves its mark: the next visit goes without, the one after tries again. */
  may: boolean;
  /** Programs are being made now, or not (any more): the mark stands only meanwhile, so that an app closed
      in the middle of a game is not taken for one that died. */
  busy(now: boolean): void;
  /** The graphics context was lost: if programs were being made, it may have been their doing, and the mark
      stays whatever follows (the page is loaded again). */
  lost(): void;
}

export function trying(store: Store): Trying {
  let marked = false, gone = false;
  const say = (f: () => void) => { try { f(); } catch { /* (no storage: no memory of it either) */ } };
  let may = true;
  say(() => { may = !store?.getItem(TRYING); });
  say(() => store?.removeItem(TRYING));
  return {
    may,
    busy(now) {
      if (gone || now === marked) return;
      marked = now;
      say(() => (now ? store?.setItem(TRYING, "1") : store?.removeItem(TRYING)));
    },
    lost() { gone = true; },
  };
}
