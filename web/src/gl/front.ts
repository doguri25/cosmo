// v4.9 P1: puts the layer of state.ts and programs.ts on the game canvas. The shell makes the context
// itself, before the engine is there, with the attributes the engine will ask for: a canvas has one
// context, and the engine gets this one.
//   ?gl=plain   no layer at all (comparisons, or a browser it does not suit)
//   ?gl=nopre   the layer, but no program made ahead
//   ?gl=record  keeps the sources of all the engine links (tools/web/record_shaders.mjs)

import { frontPrograms, type ProgramFront, type Recipe } from "./programs";
import { pace } from "./pace";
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
  /** animation frames let go by because the GPU was behind (pace.ts) */
  held: number;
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
    /** what the engine asks for its next frame (tools/web/finish_web.py) */
    __exolens_raf?: (frame: FrameRequestCallback) => number;
    __exolens?: { scene: string; detail?: string };
  }
}

export function frontCanvas(canvas: HTMLCanvasElement, mode: GlMode): GlFront | null {
  if (mode === "plain") return null;
  const gl = canvas.getContext("webgl2", ENGINE_CONTEXT) as WebGL2RenderingContext | null;
  if (!gl) return null;   // (the engine says so itself)
  const paced = pace(gl, (f) => window.requestAnimationFrame(f), navigator.vendor.startsWith("Apple"), (now) => tick(now));
  const state = filterState(gl);
  const programs = frontPrograms(gl, state, mode === "record");
  let attributes = "";
  const getContext = canvas.getContext.bind(canvas) as (type: string, o?: Record<string, unknown>) => RenderingContext | null;
  canvas.getContext = ((type: string, o?: Record<string, unknown>) => {
    attributes = Object.entries(ENGINE_CONTEXT).filter(([k, v]) => o && k in o && o[k] !== v).map(([k]) => `${k}=${String(o![k])}`).join();
    return getContext(type, o);
  }) as typeof canvas.getContext;

  let last = 0, since = 0, frames = 0, sent = 0, draws = 0, dropped = 0, held = 0, made = 0;
  const second = { fps: 0, draws: 0, calls: 0, dropped: 0, held: 0 };
  const long: [number, string, number][] = [];
  const tick = (now: number) => {   // (before each frame of the engine)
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
      Object.assign(second, { fps: Math.round((frames * 1000) / (now - since)), draws: Math.round((state.draws - draws) / frames), calls: Math.round((state.sent - sent) / frames), dropped: Math.round((state.dropped - dropped) / frames), held: paced.stats.held - held });
      since = now; frames = 0; sent = state.sent; draws = state.draws; dropped = state.dropped; held = paced.stats.held;
    }
  };
  window.__exolens_raf = paced.next;
  document.addEventListener("visibilitychange", () => { last = 0; });

  const front: GlFront = {
    gl, mode, state, programs, recipes: 0,
    numbers: () => ({ mode, programs: { recipes: front.recipes, ...programs.stats, ms: Math.round(programs.stats.ms) }, ...second, long: long.slice(), attributes }),
  };
  window.__exolens_gl = front.numbers;
  if (programs.recorded) window.__exolens_gl_recorded = () => programs.recorded!;
  return front;
}
