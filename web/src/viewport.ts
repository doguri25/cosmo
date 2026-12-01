// The game canvas covers the safe area only: in a home-screen app (viewport-fit=cover, translucent
// status bar) the notch, the status bar and the home indicator keep the page colour and the game's
// HUD never sits under them. Godot runs with canvas_resize_policy=0 (export preset), so it takes
// whatever size this gives the canvas: CSS size x devicePixelRatio, like its own adaptive policy,
// except on phones and tablets (touch, coarse pointer): at most PHONE_MAX_DPR device pixels per CSS
// pixel. A 3x iPhone then upscales the 3D, draws the HUD and composites 4/9 of the pixels (v4.3);
// text stays sharp at 2x.

/** Phones and tablets draw the canvas at most this many device pixels per CSS pixel. */
export const PHONE_MAX_DPR = 2;

export function canvasScale(dpr: number, coarseTouch: boolean): number {
  const d = dpr > 0 ? dpr : 1;
  return coarseTouch ? Math.min(d, PHONE_MAX_DPR) : d;
}

function isCoarseTouch(): boolean {
  return (navigator.maxTouchPoints || 0) > 0 && window.matchMedia("(pointer: coarse)").matches;
}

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

export function fitCanvas(canvas: HTMLCanvasElement, probe: HTMLElement): void {
  const inset = readInsets(probe);
  const w = Math.max(1, Math.floor(window.innerWidth - inset.left - inset.right));
  const h = Math.max(1, Math.floor(window.innerHeight - inset.top - inset.bottom));
  const dpr = canvasScale(window.devicePixelRatio || 1, isCoarseTouch());
  const st = canvas.style;
  st.left = `${inset.left}px`;
  st.top = `${inset.top}px`;
  st.width = `${w}px`;
  st.height = `${h}px`;
  const bw = Math.floor(w * dpr);
  const bh = Math.floor(h * dpr);
  if (canvas.width !== bw || canvas.height !== bh) {
    canvas.width = bw;
    canvas.height = bh;
  }
}

export function keepCanvasFitted(canvas: HTMLCanvasElement, probe: HTMLElement): () => void {
  let queued = 0;
  const refit = () => {
    if (queued) return;
    queued = window.requestAnimationFrame(() => {
      queued = 0;
      fitCanvas(canvas, probe);
    });
  };
  fitCanvas(canvas, probe);
  window.addEventListener("resize", refit);
  window.addEventListener("orientationchange", refit);
  window.visualViewport?.addEventListener("resize", refit);
  return () => {
    window.removeEventListener("resize", refit);
    window.removeEventListener("orientationchange", refit);
    window.visualViewport?.removeEventListener("resize", refit);
  };
}
