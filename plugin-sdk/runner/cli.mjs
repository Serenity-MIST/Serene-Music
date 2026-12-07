// Call one plugin function from the command line.
//
//   node --experimental-vm-modules runner/cli.mjs <pluginDir> <function> '<json arg>' [--set key=value ...]
//
// Examples:
//   ... cli.mjs plugins/deezer search '{"text":"daft punk","types":["track"],"limit":3}'
//   ... cli.mjs plugins/lrclib getLyrics '{"title":"Get Lucky","artist":"Daft Punk"}'
//   ... cli.mjs plugins/spotify-import importPlaylist '"https://open.spotify.com/playlist/..."'

import { loadPlugin } from "./loader.mjs";

const [dir, fn, rawArg, ...rest] = process.argv.slice(2);
if (!dir || !fn) {
  console.error("usage: cli.mjs <pluginDir> <function> '<json arg>' [--set key=value ...]");
  process.exit(2);
}
const settings = {};
for (let i = 0; i < rest.length; i++) {
  if (rest[i] === "--set" && rest[i + 1]) {
    const [k, ...v] = rest[++i].split("=");
    settings[k] = v.join("=");
  }
}
// Keys can also come from the environment so they never land in shell history:
// SERENE_SETTING_<pluginid with dots as _>_<key>, e.g. SERENE_SETTING_SERENE_SPOTIFY_IMPORT_clientId
const plugin = await loadPlugin(dir, { settings });
const prefix = `SERENE_SETTING_${plugin.manifest.id.replace(/[.-]/g, "_").toUpperCase()}_`;
const envSettings = Object.fromEntries(
  Object.entries(process.env)
    .filter(([k]) => k.startsWith(prefix))
    .map(([k, v]) => [k.slice(prefix.length), v]),
);
const p = Object.keys(envSettings).length ? await loadPlugin(dir, { settings: { ...envSettings, ...settings } }) : plugin;

const arg = rawArg === undefined ? undefined : JSON.parse(rawArg);
const t0 = Date.now();
try {
  const result = await p.call(fn, arg);
  console.log(JSON.stringify(result, null, 2));
  console.error(`\n${p.manifest.id}.${fn}: ${Date.now() - t0} ms, ${p.stats.requests} request(s)`);
} catch (e) {
  console.error(`${p.manifest.id}.${fn} failed: ${e.code ? `[${e.code}] ` : ""}${e.message}`);
  process.exit(1);
}
