// The shader sources of a first visit (tools/web/shader_recipes.mjs packs them).
import type { Recipe } from "./programs";

export interface RecipeFile {
  format: number;
  /** so many, from the start, are the first visit's; the others are the other planets' */
  first: number;
  /** every line of every source, once */
  lines: string[];
  /** a source: first line, how many, first line, how many ... */
  shaders: number[][];
  /** vertex source, fragment source, transform feedback names and mode */
  programs: ([number, number] | [number, number, string[], number])[];
}

/** The one line of Godot's shaders that depends on the device (rasterizer_canvas_gles3.cpp): how many 2D
    lights fit a uniform block. Recorded where 256 do. */
const LIGHTS = "#define MAX_LIGHTS 256", FEWER_LIGHTS = "#define MAX_LIGHTS 64";

/** How many are the first visit's (a file that does not say: all). */
export const firstOf = (file: RecipeFile): number => file.first ?? file.programs?.length ?? 0;

/** Each source is put together when it is wanted: all of them at once would be 60 MB of text.
    `block`: the device's MAX_UNIFORM_BLOCK_SIZE. */
export function openRecipes(file: RecipeFile, block = 65536): (() => Recipe)[] {
  if (!file || file.format !== 1) return [];
  if (block < 65536) file.lines = file.lines.map((l) => (l === LIGHTS ? FEWER_LIGHTS : l));
  const text = (i: number) => {
    const runs = file.shaders[i], parts: string[] = [];
    for (let k = 0; k < runs.length; k += 2) parts.push(file.lines.slice(runs[k], runs[k] + runs[k + 1]).join("\n"));
    return parts.join("\n");
  };
  return file.programs.map(([v, f, tf, mode]) => () => ({ vs: text(v), fs: text(f), tf: tf || null, mode: mode || 0 }));
}
