import { defineConfig } from "vite";
import { viteSingleFile } from "vite-plugin-singlefile";

// One self-contained HTML file (JS, CSS and fonts inlined) that Godot uses as its
// custom HTML shell. Godot's $GODOT_* placeholders in index.html pass through untouched.
export default defineConfig({
  plugins: [viteSingleFile()],
  build: { outDir: "dist", emptyOutDir: true, target: "es2020" },
});
