// Offline checks, no network: every manifest (built-ins, examples, fixtures)
// against the schema, every plugin loads in the sandbox and exports what it
// declares, and repo.json matches its schema.
//
//   node --experimental-vm-modules runner/validate.mjs

import { readFile, readdir } from "node:fs/promises";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { loadManifest, loadPlugin } from "./loader.mjs";
import { validate } from "./schema-check.mjs";

const SDK = join(dirname(fileURLToPath(import.meta.url)), "..");
let bad = 0;

async function dirsIn(rel) {
  return (await readdir(join(SDK, rel), { withFileTypes: true })).filter((e) => e.isDirectory()).map((e) => `${rel}/${e.name}`);
}

for (const dir of [...(await dirsIn("plugins")), ...(await dirsIn("examples")), ...(await dirsIn("runner/fixtures"))]) {
  const { manifest, errors } = await loadManifest(join(SDK, dir));
  if (errors.length) {
    bad++;
    console.log(`FAIL  ${dir}/manifest.json\n      - ${errors.join("\n      - ")}`);
    continue;
  }
  try {
    await loadPlugin(join(SDK, dir), { log: () => {} });
    console.log(`ok    ${dir}  ${manifest.id}@${manifest.version} [${manifest.kinds.join(", ")}] ${manifest.provides.join(", ")}`);
  } catch (e) {
    bad++;
    console.log(`FAIL  ${dir}: ${e.message}`);
  }
}

const repoSchema = JSON.parse(await readFile(join(SDK, "schema/repo.schema.json"), "utf8"));
const repo = JSON.parse(await readFile(join(SDK, "plugins/repo.json"), "utf8"));
const repoErrors = validate(repoSchema, repo);
if (repoErrors.length) {
  bad++;
  console.log(`FAIL  plugins/repo.json\n      - ${repoErrors.join("\n      - ")}`);
} else {
  console.log(`ok    plugins/repo.json  ${repo.plugins.length} plugins`);
}

// Negative checks: the schema must reject these.
const manifestSchema = JSON.parse(await readFile(join(SDK, "schema/manifest.schema.json"), "utf8"));
const base = { sdk: 1, id: "x.y", name: "X", version: "1.0.0", kinds: ["metadata"], provides: ["search"], domains: ["a.example"], rateLimit: { requests: 1, perSeconds: 1 } };
for (const [why, m] of [
  ["missing rateLimit", { ...base, rateLimit: undefined }],
  ["bad id", { ...base, id: "NoDots" }],
  ["bad version", { ...base, version: "1.0" }],
  ["unknown kind", { ...base, kinds: ["video"] }],
  ["domain with scheme", { ...base, domains: ["https://a.example"] }],
  ["unknown field", { ...base, extra: true }],
]) {
  const clean = JSON.parse(JSON.stringify(m));
  if (!validate(manifestSchema, clean).length) {
    bad++;
    console.log(`FAIL  schema accepted a manifest with ${why}`);
  }
}
console.log(bad ? `\n${bad} problem(s)` : "\nall valid");
process.exit(bad ? 1 : 0);
