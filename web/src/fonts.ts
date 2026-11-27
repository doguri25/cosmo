// Latin display fonts for the loader, woff2 only (inlined by vite-plugin-singlefile).
import russo from "@fontsource/russo-one/files/russo-one-latin-400-normal.woff2";
import chakra from "@fontsource/chakra-petch/files/chakra-petch-latin-600-normal.woff2";

export function loadFonts(): void {
  if (!("fonts" in document) || typeof FontFace === "undefined") return;
  for (const [family, url, weight] of [["Russo One", russo, "400"], ["Chakra Petch", chakra, "600"]] as const) {
    const face = new FontFace(family, `url(${url}) format("woff2")`, { weight, display: "swap" });
    document.fonts.add(face);
    face.load().catch(() => { /* fall back to system fonts */ });
  }
}
