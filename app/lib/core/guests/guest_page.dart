/// The one page guests see. Everything that comes from outside is put in with
/// `textContent`, never as HTML. [nonce] lets only this script and style run.
library;

String guestPage(String nonce) => '''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Add a song</title>
<style nonce="$nonce">
:root { color-scheme: dark }
* { box-sizing: border-box }
body { margin: 0 auto; max-width: 560px; padding: 24px 16px 64px; background: #04181d; color: #eef4f3; font: 16px/1.4 system-ui, sans-serif }
h1 { font-size: 26px; margin: 0 0 4px }
h2 { font-size: 15px; margin: 32px 0 8px; color: #e8a94a }
p { margin: 0 0 16px; color: #a9bcbd }
input { width: 100%; padding: 14px 18px; border: 0; border-radius: 999px; background: #0f2c34; color: inherit; font: inherit }
input:focus-visible, button:focus-visible { outline: 2px solid #e8a94a; outline-offset: 2px }
ul { list-style: none; margin: 0; padding: 0 }
li { display: flex; align-items: center; gap: 12px; min-height: 56px; border-bottom: 1px solid #123640 }
li div { flex: 1; min-width: 0 }
.t, .a { overflow: hidden; text-overflow: ellipsis; white-space: nowrap }
.a { color: #a9bcbd; font-size: 14px }
button { min-height: 44px; padding: 0 18px; border: 0; border-radius: 999px; background: #e8a94a; color: #1b1204; font: inherit; font-weight: 600 }
button:disabled { background: #123640; color: #a9bcbd }
#say { min-height: 24px; margin: 12px 0 }
</style>
</head>
<body>
<h1>Add a song</h1>
<p>It plays after the songs already waiting.</p>
<input id="q" type="search" maxlength="100" placeholder="Song or artist" aria-label="Song or artist" autocomplete="off">
<div id="say" role="status"></div>
<ul id="found"></ul>
<h2>Coming up</h2>
<ul id="next"></ul>
<script nonce="$nonce">
'use strict';
const \$ = (id) => document.getElementById(id);
const say = (t) => { \$('say').textContent = t || ''; };
function row(song, button) {
  const li = document.createElement('li');
  const box = document.createElement('div');
  for (const [cls, text] of [['t', song.title], ['a', song.artist]]) {
    const d = document.createElement('div');
    d.className = cls;
    d.textContent = text;
    box.append(d);
  }
  li.append(box);
  if (button) li.append(button);
  return li;
}
async function ask(path, body) {
  const r = await fetch(path, body ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) } : {});
  const v = await r.json();
  if (!r.ok) throw new Error(v.error || 'That did not work');
  return v;
}
const plain = (e) => e instanceof TypeError ? 'Sharing is off, or you are on another network' : e.message;
let wait = 0, turn = 0;
\$('q').addEventListener('input', () => { clearTimeout(wait); wait = setTimeout(search, 500); });
async function search() {
  const mine = ++turn;
  const text = \$('q').value.trim();
  if (text.length < 2) { \$('found').replaceChildren(); say(); return; }
  say('Searching...');
  try {
    const v = await ask('search?q=' + encodeURIComponent(text));
    if (mine !== turn) return;
    say(v.songs.length ? '' : 'Nothing found');
    \$('found').replaceChildren(...v.songs.map((s) => {
      const b = document.createElement('button');
      b.textContent = 'Add';
      b.setAttribute('aria-label', 'Add ' + s.title);
      b.addEventListener('click', async () => {
        b.disabled = true;
        try { await ask('add', { id: s.id }); b.textContent = 'Added'; say(); queue(); }
        catch (e) { b.disabled = false; say(plain(e)); }
      });
      return row(s, b);
    }));
  } catch (e) { if (mine === turn) say(plain(e)); }
}
async function queue() {
  try {
    const v = await ask('queue');
    const all = (v.now ? [{ title: v.now.title, artist: v.now.artist + ' (playing now)' }] : []).concat(v.next);
    \$('next').replaceChildren(...all.map((s) => row(s)));
  } catch (e) { /* shown when something is tapped */ }
}
queue();
setInterval(() => { if (!document.hidden) queue(); }, 8000);
</script>
</body>
</html>
''';
