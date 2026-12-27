// Writes how big Serene's code is into the README. Run it before a release:
//   node scripts/count-code.mjs
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const kinds = { dart: 'Dart', rs: 'Rust', kt: 'Kotlin', cpp: 'C++', h: 'C++', js: 'JavaScript', mjs: 'JavaScript', ts: 'JavaScript', sql: 'SQL' };
// Not written by hand.
const made = /(^|\/)(graphify-out|generated|third_party|vendor|node_modules|dist)\/|frb_generated|generated_plugin_registrant|\.(g|freezed)\.dart$/;

const by = {};
let files = 0, lines = 0, tests = 0;
for (const f of execFileSync('git', ['ls-files', '-z'], { cwd: root, maxBuffer: 1 << 26 }).toString().split('\0')) {
  const kind = kinds[f.split('.').pop()];
  if (!kind || made.test(f)) continue;
  const n = readFileSync(root + f, 'utf8').split('\n').filter((l) => l.trim()).length;
  by[kind] = (by[kind] ?? 0) + n;
  files++;
  lines += n;
  if (/(^|\/)tests?\//.test(f)) tests += n;
}
const num = (n) => n.toLocaleString('en-GB');
const share = Object.entries(by).sort((a, b) => b[1] - a[1]).map(([k, n]) => `${k} ${num(n)}`).join(' · ');
const text = `<!-- code count: scripts/count-code.mjs -->
<div align="center">

### ${num(lines)} lines of code in ${num(files)} files

<sub>${share}</sub><br>
<sub>${num(tests)} of those lines are tests. Empty lines and generated files are not counted.</sub>

</div>
<!-- end of code count -->`;
const at = root + 'README.md';
const old = readFileSync(at, 'utf8');
const now = old.replace(/<!-- code count:[^]*?<!-- end of code count -->/, () => text);
if (!now.includes(text)) throw new Error('README.md has no place for the code count');
writeFileSync(at, now);
console.log(`${num(lines)} lines in ${num(files)} files: ${share}`);
