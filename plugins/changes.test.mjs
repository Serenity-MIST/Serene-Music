import test from "node:test";
import assert from "node:assert/strict";
import { readFile, readdir, access } from "node:fs/promises";
import { parseChanges, readChanges } from "./changes.mjs";

test("a changelog becomes versions with their lines", () => {
  assert.deepEqual(parseChanges("# X\n\n## 0.2.0\n- One.\n- Two.\n\n## 0.1.0\n"), [{ version: "0.2.0", text: "One.\nTwo." }]);
});

test("every source with a changelog says what its version changed", async () => {
  for (const d of await readdir(new URL(".", import.meta.url), { withFileTypes: true })) {
    const at = (f) => new URL(`${d.name}/${f}`, import.meta.url);
    if (!d.isDirectory() || !(await access(at("CHANGELOG.md")).then(() => true, () => false))) continue;
    const { version } = JSON.parse(await readFile(at("manifest.json"), "utf8"));
    assert.equal((await readChanges(at("CHANGELOG.md")))[0].version, version, d.name);
  }
});
