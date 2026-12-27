// Draws the PC app's pictures (app/assets/scenes) as shades of grey with HyperFrames.
// Run in an empty folder with art.js beside it: npm i hyperframes && node gen.mjs [names]
// Each picture lands in out/<name>; turn it into app/assets/scenes/<name>.webp.
// CHROME: the path of a Chrome or Chromium.
import fs from 'fs';import {execFile} from 'child_process';
const js=fs.readFileSync('art.js','utf8');const only=process.argv.slice(2);
const all={hero:[2400,860],...Object.fromEntries(['lowTide','lantern','north','bloom','dust','ember','mist'].map(k=>[`wide_${k}`,[2400,860]])),lowTide:0,lantern:0,north:0,bloom:0,dust:0,liked:0,ember:0,mist:0,artist:0};
await Promise.all(Object.entries(all).filter(([k])=>!only.length||only.includes(k)).map(([k,s])=>new Promise(r=>{const [w,h]=s||[720,720];fs.mkdirSync(`art/${k}`,{recursive:true});
fs.writeFileSync(`art/${k}/index.html`,`<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=${w}, height=${h}"><style>body{margin:0;background:#000}canvas{display:block}</style></head><body><div id="root" data-composition-id="${k}" data-start="0" data-duration="1" data-width="${w}" data-height="${h}" style="width:${w}px;height:${h}px;position:relative;overflow:hidden"><canvas id="c"></canvas></div><script>${js.replace('SIZE_W',w).replace('SIZE_H',h).replace('SCENE',k.replace('wide_',''))}
window.__timelines=window.__timelines||{};</script></body></html>`);
execFile('npx',['hyperframes','snapshot',`art/${k}`,'--at','0','--no-end','-o',`out/${k}`],{env:{...process.env,HYPERFRAMES_BROWSER_PATH:process.env.CHROME,PRODUCER_HEADLESS_SHELL_PATH:process.env.CHROME,DO_NOT_TRACK:'1',HYPERFRAMES_NO_TELEMETRY:'1'},timeout:110000},(e,o,er)=>{console.log(k,e?(o+er).slice(-500):'ok');r()})})));
