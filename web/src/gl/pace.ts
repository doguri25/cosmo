// v4.9 P5: how far the GPU may fall behind. A browser asks for the next frame whether the GPU has drawn
// the last ones or not: a game whose CPU part got quick can be 20 frames ahead of a slow GPU (measured
// on a software one: 4.3 s), and all that time passes between a touch and its picture, before a
// screenshot, and before the page can go. So the engine's next frame waits while MOST_BEHIND frames are
// not drawn yet. The game loses no picture by it: the GPU draws as many a second as before.
//
// The engine asks for its frames through window.__exolens_raf (tools/web/finish_web.py puts it into the
// engine's glue).

/** What a phone's GPU has in work anyway at 60 a second: fewer would cost frames where none are late. */
export const MOST_BEHIND = 3;
/** A fence that never passes (a driver's fault) must not stop the game. */
export const LONGEST_HOLD_MS = 5000;

const COMPLETE = 37143, SYNC_STATUS = 37140, UNSIGNALED = 37144;

export interface Pace {
  /** requestAnimationFrame for the engine */
  next(frame: FrameRequestCallback): number;
  stats: { /** animation frames let go by */ held: number };
}

/** `itself`: the browser waits for its GPU on its own (WebKit: three frames), and a question about a
    fence would make the page wait for the GPU process each frame. `drawing` hears of each frame. */
export function pace(gl: WebGL2RenderingContext, raf: (f: FrameRequestCallback) => number, itself: boolean, drawing?: (now: number) => void): Pace {
  // (the methods as they are now: state.ts answers for them afterwards)
  const fence = gl.fenceSync.bind(gl), status = gl.getSyncParameter.bind(gl), drop = gl.deleteSync.bind(gl), flush = gl.flush.bind(gl);
  const under: WebGLSync[] = [];
  const stats = { held: 0 };
  let since = 0;   // held up since then (0: not)
  const behind = () => {
    while (under.length && status(under[0], SYNC_STATUS) !== UNSIGNALED) drop(under.shift()!);
    return under.length >= MOST_BEHIND;
  };
  return {
    stats,
    next: (frame) => {
      const turn = (now: number) => {
        if (!itself && behind()) {
          since ||= now;
          if (now - since < LONGEST_HOLD_MS) { stats.held++; raf(turn); return; }
          while (under.length) drop(under.shift()!);
        }
        since = 0;
        drawing?.(now);
        frame(now);
        if (itself) return;
        const f = fence(COMPLETE, 0);
        if (f) under.push(f);
        flush();
      };
      return raf(turn);
    },
  };
}
