// Which game pack this device downloads (tools/build_web.sh writes two):
//   index.pck         desktop textures (S3TC/BPTC)
//   index.mobile.pck  phone textures (ETC2/ASTC), large ones one mip level smaller
// Chosen by what the GPU can decode, never by the user agent alone: iPadOS Safari sends a Mac UA.
// On the web Godot always treats ETC2 as supported (drivers/gles3/storage/config.cpp), so the phone
// pack is only for GPUs that report WEBGL_compressed_texture_etc; S3TC textures without S3TC are
// decoded on the CPU instead, so the desktop pack is the safe fallback.

export type PackKind = "desktop" | "mobile";

export interface TextureSupport {
  s3tc: boolean;
  etc: boolean;
  astc: boolean;
}

export interface DeviceHints {
  touchPoints: number;
  coarsePointer: boolean;
  uaMobile: boolean | null; // navigator.userAgentData.mobile where the browser has it
}

export interface PackChoice {
  kind: PackKind;
  reason: string;
}

export function probeTextures(): TextureSupport {
  const none = { s3tc: false, etc: false, astc: false };
  try {
    const gl = document.createElement("canvas").getContext("webgl2");
    if (!gl) return none;
    const ext = new Set(gl.getSupportedExtensions() || []);
    const out = {
      s3tc: ext.has("WEBGL_compressed_texture_s3tc"),
      etc: ext.has("WEBGL_compressed_texture_etc"),
      astc: ext.has("WEBGL_compressed_texture_astc"),
    };
    gl.getExtension("WEBGL_lose_context")?.loseContext();
    return out;
  } catch {
    return none;
  }
}

export function deviceHints(): DeviceHints {
  const uad = (navigator as Navigator & { userAgentData?: { mobile?: boolean } }).userAgentData;
  return {
    touchPoints: navigator.maxTouchPoints || 0,
    coarsePointer: window.matchMedia("(pointer: coarse)").matches,
    uaMobile: typeof uad?.mobile === "boolean" ? uad.mobile : null,
  };
}

/** A phone or tablet: the one rule the shell (pack, canvas scale) and the game (InputMode, via
 *  window.__exolens_handheld) share. An iPad says "Mac" but has touch and a coarse pointer. */
export function isHandheld(d: DeviceHints): boolean {
  return d.uaMobile === true || (d.coarsePointer && d.touchPoints > 1);
}

export function choosePack(t: TextureSupport, d: DeviceHints, override: string | null = null): PackChoice {
  if (override === "mobile" && t.etc) return { kind: "mobile", reason: "?pack=mobile" };
  if (override === "desktop") return { kind: "desktop", reason: "?pack=desktop" };
  if (!t.etc) return { kind: "desktop", reason: "no ETC2 textures on this GPU" };
  if (!t.s3tc) return { kind: "mobile", reason: "ETC2 without S3TC" };
  // both formats decode natively: phones and tablets (an iPad with an M chip says "Mac") take the
  // smaller pack, computers keep the full-size textures
  return isHandheld(d) ? { kind: "mobile", reason: "touch device with ETC2" } : { kind: "desktop", reason: "S3TC on a computer" };
}
