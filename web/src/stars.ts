// Canvas2D layer: warp-speed star streaks that speed up with progress, and the
// circular progress ring (track, gradient arc, rotating ticks, glowing head).

const PRIMARY = "#38E0F8";
const ACCENT = "#F43F5E";
const HIGHLIGHT = "#FBBF24";

interface Star { x: number; y: number; z: number; pz: number }

export function startStars(canvas: HTMLCanvasElement, ringEl: HTMLElement, progress: () => number,
    indeterminate: () => boolean, reduceMotion: boolean): () => void {
  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error("Canvas2D unavailable");
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  const count = window.innerWidth < 700 ? 110 : 200;
  const stars: Star[] = [];
  for (let i = 0; i < count; i++) stars.push(spawn(Math.random()));
  let raf = 0;
  let last = performance.now();
  let spin = 0;
  let shown = 0;

  const frame = (now: number) => {
    const dt = Math.min(0.05, (now - last) / 1000);
    last = now;
    const w = canvas.clientWidth;
    const h = canvas.clientHeight;
    if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
      canvas.width = Math.floor(w * dpr);
      canvas.height = Math.floor(h * dpr);
    }
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    const p = progress();
    shown += (p - shown) * Math.min(1, dt * 6);

    // star streaks, flying out from the centre
    const cx = w / 2;
    const cy = h * 0.46;
    const speed = reduceMotion ? 0 : 0.12 + shown * 0.9;
    ctx.lineCap = "round";
    for (const s of stars) {
      s.pz = s.z;
      s.z -= dt * speed;
      if (s.z <= 0.02) Object.assign(s, spawn(1));
      const k = 0.5 * Math.max(w, h);
      const x = cx + (s.x / s.z) * k * 0.25;
      const y = cy + (s.y / s.z) * k * 0.25;
      const px = cx + (s.x / s.pz) * k * 0.25;
      const py = cy + (s.y / s.pz) * k * 0.25;
      if (x < -20 || x > w + 20 || y < -20 || y > h + 20) { Object.assign(s, spawn(1)); continue; }
      const a = Math.min(1, (1 - s.z) * 1.4);
      ctx.strokeStyle = `rgba(226, 243, 251, ${a * 0.85})`;
      ctx.lineWidth = Math.max(0.6, (1 - s.z) * 2.2);
      ctx.beginPath();
      ctx.moveTo(px, py);
      ctx.lineTo(x, y);
      ctx.stroke();
    }

    // progress ring centred on the HTML slot
    const r = ringEl.getBoundingClientRect();
    const rx = r.left + r.width / 2;
    const ry = r.top + r.height / 2;
    const rad = r.width / 2 - 8;
    if (rad <= 0) {   // the loader is hidden (error card): stars only
      raf = requestAnimationFrame(frame);
      return;
    }
    if (!reduceMotion) spin += dt * 0.6;
    ctx.lineWidth = 6;
    ctx.strokeStyle = "rgba(56, 224, 248, 0.14)";
    ctx.beginPath();
    ctx.arc(rx, ry, rad, 0, Math.PI * 2);
    ctx.stroke();
    // ticks
    for (let i = 0; i < 36; i++) {
      const a = spin + (i / 36) * Math.PI * 2;
      const lit = (i / 36) < shown;
      ctx.strokeStyle = lit ? "rgba(251, 191, 36, 0.8)" : "rgba(148, 163, 184, 0.25)";
      ctx.lineWidth = i % 3 === 0 ? 2.5 : 1.2;
      ctx.beginPath();
      ctx.moveTo(rx + Math.cos(a) * (rad + 12), ry + Math.sin(a) * (rad + 12));
      ctx.lineTo(rx + Math.cos(a) * (rad + (i % 3 === 0 ? 20 : 16)), ry + Math.sin(a) * (rad + (i % 3 === 0 ? 20 : 16)));
      ctx.stroke();
    }
    const start = -Math.PI / 2;
    if (indeterminate()) {
      const a0 = start + spin * 3;
      arc(ctx, rx, ry, rad, a0, a0 + Math.PI * 0.6, PRIMARY);
    } else if (shown > 0.001) {
      const end = start + shown * Math.PI * 2;
      arc(ctx, rx, ry, rad, start, end, shown > 0.98 ? HIGHLIGHT : null);
      ctx.shadowColor = ACCENT;
      ctx.shadowBlur = 18;
      ctx.fillStyle = "#FFFFFF";
      ctx.beginPath();
      ctx.arc(rx + Math.cos(end) * rad, ry + Math.sin(end) * rad, 5, 0, Math.PI * 2);
      ctx.fill();
      ctx.shadowBlur = 0;
    }
    raf = requestAnimationFrame(frame);
  };
  raf = requestAnimationFrame(frame);
  return () => cancelAnimationFrame(raf);
}

function arc(ctx: CanvasRenderingContext2D, x: number, y: number, r: number, a0: number, a1: number, solid: string | null) {
  let style: string | CanvasGradient = solid ?? PRIMARY;
  if (!solid && typeof ctx.createConicGradient === "function") {
    const g = ctx.createConicGradient(-Math.PI / 2, x, y);
    g.addColorStop(0, PRIMARY);
    g.addColorStop(0.6, "#A78BFA");
    g.addColorStop(1, ACCENT);
    style = g;
  }
  ctx.strokeStyle = style;
  ctx.lineWidth = 6;
  ctx.shadowColor = PRIMARY;
  ctx.shadowBlur = 14;
  ctx.beginPath();
  ctx.arc(x, y, r, a0, a1);
  ctx.stroke();
  ctx.shadowBlur = 0;
}

function spawn(zMax: number): Star {
  const a = Math.random() * Math.PI * 2;
  const d = 0.15 + Math.random() * 1.6;
  const z = 0.15 + Math.random() * zMax;
  return { x: Math.cos(a) * d, y: Math.sin(a) * d, z, pz: z };
}
