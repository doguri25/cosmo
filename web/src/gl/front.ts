// v4.9 P1: puts the layer of state.ts and programs.ts on the game canvas. The shell makes the context
// itself, before the engine is there, with the attributes the engine will ask for: a canvas has one
// context, and the engine gets this one.
//   ?gl=plain   no layer at all (comparisons, or a browser it does not suit)
//   ?gl=nopre   the layer, but no program made ahead
//   ?gl=record  keeps the sources of all the engine links (tools/web/record_shaders.mjs)

import { frontPrograms, type ProgramFront, type Recipe } from "./programs";
import { filterState, type GlStats } from "./state";

export type GlMode = "on" | "plain" | "nopre" | "record";

/** What Godot's web display asks for (tools/web/finish_web.py takes the glue's hidden back buffer away). */
export const ENGINE_CONTEXT = {
  alpha: false, depth: true, stencil: false, antialias: false, premultipliedAlpha: true, preserveDrawingBuffer: false,
  powerPreference: "default", failIfMajorPerformanceCaveat: false,
} as const;

/** A frame later than this is told in the numbers (ms). */
const LONG_MS = 100;

export interface GlNumbers {
  mode: GlMode;
  programs: { recipes: number; ready: number; used: number; late: number; made: number; ms: number; failed: number };
  /** of the last whole second */
  fps: number;
  draws: number;
  calls: number;
  dropped: number;
  /** the longest frames since the game is on the screen: ms, scene, programs made in it */
  long: [number, string, number][];
  attributes: string;
}

export interface GlFront {
  gl: WebGL2RenderingContext;
  mode: GlMode;
  state: GlStats;
  programs: ProgramFront;
  recipes: number;
  numbers(): GlNumbers;
}

export function glMode(search: string): GlMode {
  const m = new URLSearchParams(search).get("gl");
  return m === "plain" || m === "nopre" || m === "record" ? m : "on";
}

declare global {
  interface Window {
    __exolens_gl?: () => GlNumbers;
    __exolens_gl_recorded?: () => Recipe[];
    __exolens?: { scene: string; detail?: string };
  }
}

export function frontCanvas(canvas: HTMLCanvasElement, mode: GlMode): GlFront | null {
  if (mode === "plain") return null;
  const gl = canvas.getContext("webgl2", ENGINE_CONTEXT) as WebGL2RenderingContext | null;
  if (!gl) return null;   // (the engine says so itself)
  const state = filterState(gl);
  const programs = frontPrograms(gl, state, mode === "record");
  let attributes = "";
  const getContext = canvas.getContext.bind(canvas) as (type: string, o?: Record<string, unknown>) => RenderingContext | null;
  canvas.getContext = ((type: string, o?: Record<string, unknown>) => {
    attributes = Object.entries(ENGINE_CONTEXT).filter(([k, v]) => o && k in o && o[k] !== v).map(([k]) => `${k}=${String(o![k])}`).join();
    return getContext(type, o);
  }) as typeof canvas.getContext;

  let last = 0, since = 0, frames = 0, sent = 0, draws = 0, dropped = 0, made = 0;
  const second = { fps: 0, draws: 0, calls: 0, dropped: 0 };
  const long: [number, string, number][] = [];
  const tick = (now: number) => {
    window.requestAnimationFrame(tick);
    state.frame++;
    frames++;
    const p = programs.stats, all = p.made + p.late;
    if (last && now - last > LONG_MS && document.visibilityState === "visible" && window.__exolens) {
      long.push([Math.round(now - last), window.__exolens.scene, all - made]);
      long.sort((a, b) => b[0] - a[0]);
      long.length = Math.min(long.length, 5);
    }
    made = all;
    last = now;
    if (now - since >= 1000) {
      Object.assign(second, { fps: Math.round((frames * 1000) / (now - since)), draws: Math.round((state.draws - draws) / frames), calls: Math.round((state.sent - sent) / frames), dropped: Math.round((state.dropped - dropped) / frames) });
      since = now; frames = 0; sent = state.sent; draws = state.draws; dropped = state.dropped;
    }
  };
  window.requestAnimationFrame(tick);
  document.addEventListener("visibilitychange", () => { last = 0; });

  const front: GlFront = {
    gl, mode, state, programs, recipes: 0,
    numbers: () => ({ mode, programs: { recipes: front.recipes, ...programs.stats, ms: Math.round(programs.stats.ms) }, ...second, long: long.slice(), attributes }),
  };
  window.__exolens_gl = front.numbers;
  if (programs.recorded) window.__exolens_gl_recorded = () => programs.recorded!;
  return front;
}

// --- programs made ahead: not after a visit in which making them ended the page -------------------------
const TRYING = "exolens-gl-trying";

/** Whether to make programs ahead in this visit. A page that dies while it does so (a phone short of
    memory) leaves its mark: the next visit goes without, the one after tries again. */
export function mayPrepare(store: Pick<Storage, "getItem" | "setItem" | "removeItem"> | null): boolean {
  if (!store) return true;
  try {
    if (store.getItem(TRYING)) { store.removeItem(TRYING); return false; }
    store.setItem(TRYING, "1");
  } catch { /* (no storage: no memory of it either) */ }
  return true;
}
export function prepared(store: Pick<Storage, "removeItem"> | null): void {
  try { store?.removeItem(TRYING); } catch { /* as above */ }
}
