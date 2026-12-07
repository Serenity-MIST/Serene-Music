// Loads a plugin folder the way the core will: validate manifest.json, run
// plugin.js as an ES module in a fresh JS realm that has only the ECMAScript
// built-ins plus `host` (no fetch, require, process, timers or files), and
// call its exports with a time limit. Needs node --experimental-vm-modules.

import vm from "node:vm";
import { readFile } from "node:fs/promises";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { createHost, HostError } from "./host.mjs";
import { validate, manifestRules } from "./schema-check.mjs";

const SDK = join(dirname(fileURLToPath(import.meta.url)), "..");
const manifestSchema = JSON.parse(await readFile(join(SDK, "schema", "manifest.schema.json"), "utf8"));

export async function loadManifest(dir) {
  const manifest = JSON.parse(await readFile(join(dir, "manifest.json"), "utf8"));
  const errors = [...validate(manifestSchema, manifest), ...manifestRules(manifest)];
  return { manifest, errors };
}

export async function loadPlugin(dir, opts = {}) {
  const { manifest, errors } = await loadManifest(dir);
  if (errors.length) throw new Error(`${dir}/manifest.json is invalid:\n  ${errors.join("\n  ")}`);

  const stats = { requests: 0, blocked: 0 };
  const host = createHost(manifest, { ...opts, stats });
  const context = vm.createContext({ host });
  // Make sure nothing Node-specific leaked into the realm.
  for (const name of ["fetch", "require", "process", "setTimeout", "URL", "Buffer", "atob"]) {
    if (vm.runInContext(`typeof ${name}`, context) !== "undefined") throw new Error(`sandbox leak: ${name}`);
  }

  const entry = manifest.entry ?? "plugin.js";
  const source = await readFile(join(dir, entry), "utf8");
  const mod = new vm.SourceTextModule(source, { context, identifier: `${manifest.id}/${entry}` });
  await mod.link((specifier) => {
    throw new Error(`${manifest.id}: imports are not allowed in plugins (tried "${specifier}")`);
  });
  await mod.evaluate({ timeout: 2000 });
  const exports = mod.namespace;

  for (const fn of manifest.provides) {
    if (typeof exports[fn] !== "function") throw new Error(`${manifest.id}: manifest provides ${fn} but plugin.js doesn't export it`);
  }
  for (const name of Object.keys(exports)) {
    if (typeof exports[name] === "function" && !manifest.provides.includes(name))
      host.log("warn", `exports ${name} but the manifest doesn't list it in provides`);
  }

  const timeoutMs = Math.min(Math.max(manifest.timeoutMs ?? 15000, 3000), 60000);

  async function call(fn, ...args) {
    if (!manifest.provides.includes(fn)) throw new HostError("unsupported", `${manifest.id} does not provide ${fn}`);
    // Arguments cross into the sandbox as plain JSON, like the core will send them.
    const clean = JSON.parse(JSON.stringify(args));
    let timer;
    const limit = new Promise((_, rej) => {
      timer = setTimeout(() => rej(new HostError("timeout", `${manifest.id}.${fn} took longer than ${timeoutMs} ms`)), timeoutMs);
    });
    try {
      const result = await Promise.race([Promise.resolve().then(() => exports[fn](...clean)), limit]);
      // Results come back as plain JSON too; anything else is a plugin bug.
      return result === undefined ? null : JSON.parse(JSON.stringify(result));
    } finally {
      clearTimeout(timer);
    }
  }

  return { manifest, call, stats, host };
}
