// The game canvas covers the safe area only: in a home-screen app (viewport-fit=cover, translucent
// status bar) the notch, the status bar and the home indicator keep the page colour and the game's
// HUD never sits under them. Godot runs with canvas_resize_policy=0 (export preset), so it takes
// whatever size this gives the canvas: CSS size x devicePixelRatio, like its own adaptive policy,
// except on phones and tablets (packs.ts isHandheld): at most PHONE_MAX_DPR device pixels per CSS
// pixel. A 3x iPhone then upscales the 3D, draws the HUD and composites 4/9 of the pixels (v4.3);
// text stays sharp at 2x.

/** Phones and tablets draw the canvas at most this many device pixels per CSS pixel. */
export const PHONE_MAX_DPR = 2;

export function canvasScale(dpr: number, coarseTouch: boolean): number {
  const d = dpr > 0 ? dpr : 1;
  return coarseTouch ? Math.min(d, PHONE_MAX_DPR) : d;
}

import { deviceHints, isHandheld } from "./packs.ts";

export interface Insets {
  top: number;
  right: number;
  bottom: number;
  left: number;
}

export function readInsets(probe: HTMLElement): Insets {
  const s = window.getComputedStyle(probe);
  const px = (v: string) => Math.max(0, parseFloat(v) || 0);
  return { top: px(s.paddingTop), right: px(s.paddingRight), bottom: px(s.paddingBottom), left: px(s.paddingLeft) };
}

export interface Screen {
  innerW: number;
  innerH: number;
  /** the web view's own height (a probe 100lvh tall) */
  largeH: number;
  insets: Insets;
  /** a home-screen app: no browser bars */
  standalone: boolean;
}

/** An iPhone's status bar is up to this tall (CSS px); a window shorter than its view by more than that
    has another reason (a keyboard). */
const STATUS_BAR_MAX = 80;
/** ... and at least this tall: a point or two is one height rounded and the other cut. */
const STATUS_BAR_MIN = 16;

/** Where the canvas goes. v4.9: a home-screen app on an iPhone may start with a window that is the status
    bar's height too short although the page begins under the bar, and with insets of 0: a black strip
    stays at the bottom and the HUD is under the clock. The view's own height tells. */
export function fitBox(s: Screen): { left: number; top: number; w: number; h: number } {
  const missing = s.standalone ? s.largeH - s.innerH : 0;
  const short = missing >= STATUS_BAR_MIN && missing <= STATUS_BAR_MAX;
  const height = short ? s.largeH : s.innerH;
  const top = short && s.insets.top === 0 ? missing : s.insets.top;
  return { left: s.insets.left, top, w: Math.max(1, Math.floor(s.innerW - s.insets.left - s.insets.right)), h: Math.max(1, Math.floor(height - top - s.insets.bottom)) };
}

/** The window as it is now. The probe covers it, with the safe area as its padding; its child is as tall
    as the view. */
export function readScreen(probe: HTMLElement): Screen {
  return {
    innerW: window.innerWidth,
    innerH: window.innerHeight,
    largeH: (probe.firstElementChild as HTMLElement | null)?.offsetHeight || window.innerHeight,
    insets: readInsets(probe),
    standalone: (navigator as { standalone?: boolean }).standalone === true || window.matchMedia("(display-mode: standalone), (display-mode: fullscreen)").matches,
  };
}

export function fitCanvas(canvas: HTMLCanvasElement, probe: HTMLElement): void {
  const { left, top, w, h } = fitBox(readScreen(probe));
  const dpr = canvasScale(window.devicePixelRatio || 1, isHandheld(deviceHints()));
  const st = canvas.style;
  st.left = `${left}px`;
  st.top = `${top}px`;
  st.width = `${w}px`;
  st.height = `${h}px`;
  const bw = Math.floor(w * dpr);
  const bh = Math.floor(h * dpr);
  if (canvas.width !== bw || canvas.height !== bh) {
    canvas.width = bw;
    canvas.height = bh;
  }
}

/** Looked at again this long after the start (ms): an app that opens may settle without telling. */
const LOOK_AGAIN = [100, 400, 1000, 2500, 6000];

export function keepCanvasFitted(canvas: HTMLCanvasElement, probe: HTMLElement): void {
  let queued = 0;
  const refit = () => {
    if (queued) return;
    queued = window.requestAnimationFrame(() => {
      queued = 0;
      fitCanvas(canvas, probe);
    });
  };
  fitCanvas(canvas, probe);
  for (const what of ["resize", "orientationchange", "pageshow"]) window.addEventListener(what, refit);
  window.visualViewport?.addEventListener("resize", refit);
  document.addEventListener("visibilitychange", refit);
  // the insets can come without any of these: they are the probe's padding, so its inner size changes
  if (typeof ResizeObserver === "function") {
    const seen = new ResizeObserver(refit);
    seen.observe(probe);
    if (probe.firstElementChild) seen.observe(probe.firstElementChild);
  }
  for (const ms of LOOK_AGAIN) window.setTimeout(refit, ms);
}
