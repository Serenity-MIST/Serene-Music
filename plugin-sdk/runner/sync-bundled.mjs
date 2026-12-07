// Copies the six built-in plugins into the Flutter app's assets so they ship
// inside the app, and writes app/assets/plugins/bundled.json listing them.
// No audio sources are bundled.
//
//   node runner/sync-bundled.mjs

import { readFile, writeFile, mkdir, rm } from "node:fs/promises";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { subdirs, readNormalised } from "./repo-lib.mjs";

const SDK = join(dirname(fileURLToPath(import.meta.url)), "..");
const OUT = join(SDK, "..", "app", "assets", "plugins");
const FILES = ["manifest.json", "plugin.js"];

await rm(OUT, { recursive: true, force: true });
await mkdir(OUT, { recursive: true });

const plugins = [];
for (const dir of await subdirs(join(SDK, "plugins"))) {
  const manifest = JSON.parse(await readFile(join(SDK, "plugins", dir, "manifest.json"), "utf8"));
  if (manifest.kinds.includes("source")) throw new Error(`${dir} is a source; sources must not be bundled`);
  await mkdir(join(OUT, dir), { recursive: true });
  for (const f of FILES) await writeFile(join(OUT, dir, f), await readNormalised(join(SDK, "plugins", dir, f)));
  plugins.push({ id: manifest.id, version: manifest.version, dir });
}

await writeFile(join(OUT, "bundled.json"), JSON.stringify({ plugins }, null, 2) + "\n");
console.log(`bundled ${plugins.length} plugins into ${OUT}: ${plugins.map((p) => `${p.id}@${p.version}`).join(", ")}`);
