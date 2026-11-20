#!/usr/bin/env node
// ui-shot-engine: drives headless Chrome over the DevTools Protocol. Spawned by `ui-shot` (python), never run by hand.
// Reads ONE job as JSON on stdin, prints log lines and a final {"type":"result",...} line on stdout.
// It never prints URLs with query strings, cookies, or credentials. Needs Node >= 22 (global WebSocket) and Google Chrome.
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');

const emit = (o) => process.stdout.write(JSON.stringify(o) + '\n');
const log = (msg) => emit({ type: 'log', msg });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const safeUrl = (u) => { try { const x = new URL(u); return { host: x.host, path: x.pathname }; } catch { return { host: '', path: '' }; } };

// querySelector that also looks inside open shadow roots (Lightning Web Security / native shadow DOM)
const DEEP = `function __q(root, sel){ var r = root.querySelector(sel); if (r) return r;
  var all = root.querySelectorAll('*'); for (var i=0;i<all.length;i++){ if (all[i].shadowRoot){ var f = __q(all[i].shadowRoot, sel); if (f) return f; } } return null; }`;

function findChrome(pref) {
  const c = [pref, process.env.CHROME_BIN, '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Chromium.app/Contents/MacOS/Chromium', '/usr/bin/google-chrome', '/usr/bin/chromium'].filter(Boolean);
  return c.find((p) => fs.existsSync(p));
}

function getJson(port, p, method = 'GET') {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port, path: p, method }, (res) => {
      let d = ''; res.on('data', (x) => (d += x)); res.on('end', () => { try { resolve(JSON.parse(d)); } catch (e) { reject(e); } });
    });
    req.on('error', reject); req.end();
  });
}

class Cdp {
  constructor(ws) { this.ws = ws; this.id = 0; this.pending = new Map(); ws.onmessage = (m) => {
    const d = JSON.parse(m.data); if (d.id && this.pending.has(d.id)) { const { res, rej } = this.pending.get(d.id); this.pending.delete(d.id); d.error ? rej(new Error(d.error.message)) : res(d.result); } }; }
  send(method, params = {}) { const id = ++this.id; this.ws.send(JSON.stringify({ id, method, params }));
    return new Promise((res, rej) => { this.pending.set(id, { res, rej }); setTimeout(() => { if (this.pending.has(id)) { this.pending.delete(id); rej(new Error('CDP timeout: ' + method)); } }, 60000); }); }
  async eval(expr) { const r = await this.send('Runtime.evaluate', { expression: expr, returnByValue: true, awaitPromise: true });
    if (r.exceptionDetails) throw new Error('page script error: ' + (r.exceptionDetails.exception?.description || r.exceptionDetails.text)); return r.result.value; }
}

async function launch(job) {
  const chrome = findChrome(job.chrome);
  if (!chrome) throw Object.assign(new Error('Google Chrome was not found. Install it or set CHROME_BIN.'), { code: 'NO_CHROME' });
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'uishot-'));
  const w = job.viewport?.width || 1440, h = job.viewport?.height || 900;
  const proc = spawn(chrome, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${dir}`, '--no-first-run', '--no-default-browser-check',
    '--disable-gpu', '--hide-scrollbars', '--disable-extensions', '--disable-background-networking', `--window-size=${w},${h}`, 'about:blank'], { stdio: 'ignore' });
  const cleanup = () => { try { proc.kill('SIGKILL'); } catch {} try { fs.rmSync(dir, { recursive: true, force: true }); } catch {} };
  process.on('exit', cleanup);
  let port = 0;
  for (let i = 0; i < 100 && !port; i++) { await sleep(150); try { port = parseInt(fs.readFileSync(path.join(dir, 'DevToolsActivePort'), 'utf8').split('\n')[0], 10) || 0; } catch {} }
  if (!port) { cleanup(); throw new Error('Chrome did not start (no DevToolsActivePort)'); }
  let target; for (let i = 0; i < 40 && !target; i++) { try { target = (await getJson(port, '/json/list')).find((t) => t.type === 'page'); } catch {} if (!target) await sleep(150); }
  if (!target) { cleanup(); throw new Error('no page target'); }
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((res, rej) => { ws.onopen = res; ws.onerror = () => rej(new Error('websocket failed')); });
  const cdp = new Cdp(ws);
  await cdp.send('Page.enable'); await cdp.send('Runtime.enable');
  await cdp.send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: false });
  return { cdp, cleanup };
}

async function goto(cdp, url) {
  await cdp.send('Page.navigate', { url });
  for (let i = 0; i < 100; i++) { await sleep(150); try { if ((await cdp.eval('document.readyState')) === 'complete') break; } catch {} }
  await sleep(300);
}
const q = (sel) => `(function(){ ${DEEP} return __q(document, ${JSON.stringify(sel)}); })()`;
async function exists(cdp, sel) { return cdp.eval(`!!${q(sel)}`); }
async function waitFor(cdp, sel, ms = 15000) { const t = Date.now(); while (Date.now() - t < ms) { try { if (await exists(cdp, sel)) return true; } catch {} await sleep(200); } return false; }
// Visible text including open shadow roots (innerText does not pierce them, and Lightning components render inside them).
const DEEPTEXT = `function __text(n){ var out=''; var kids=n.childNodes;
  for (var i=0;i<kids.length;i++){ var c=kids[i];
    if (c.nodeType===3){ out+=c.data+' '; }
    else if (c.nodeType===1){ var tag=c.tagName; if (tag==='SCRIPT'||tag==='STYLE'||tag==='NOSCRIPT') continue;
      var cs=getComputedStyle(c); if (cs.display==='none'||cs.visibility==='hidden') continue;
      if (c.shadowRoot) out+=__text(c.shadowRoot); out+=__text(c); } }
  return out; }`;
const pageText = (cdp) => cdp.eval(`(function(){ ${DEEPTEXT} return (document.body ? __text(document.body) : '').replace(/\\s+/g,' ') + ' ' + (document.title||''); })()`);
async function where(cdp) { try { return safeUrl(await cdp.eval('location.href')); } catch { return { host: '', path: '' }; } }

async function fill(cdp, sel, text) {
  return cdp.eval(`(function(){ ${DEEP} var el = __q(document, ${JSON.stringify(sel)}); if (!el) return false; el.focus();
    var proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto,'value').set.call(el, ${JSON.stringify(text)});
    el.dispatchEvent(new Event('input',{bubbles:true,composed:true})); el.dispatchEvent(new Event('change',{bubbles:true,composed:true})); return true; })()`);
}
const click = (cdp, sel) => cdp.eval(`(function(){ ${DEEP} var el = __q(document, ${JSON.stringify(sel)}); if (!el) return false; el.scrollIntoView({block:'center'}); el.click(); return true; })()`);

const ERR_TEXTS = ['your login attempt has failed', 'check your username and password', 'invalid username or password', 'incorrect username or password',
  'your account has been locked', 'account is locked', 'been frozen'];
const MFA_TEXTS = ['verification code', 'verify your identity', 'two-factor', 'multi-factor'];

async function login(cdp, lg) {
  if (!lg || lg.mode === 'none') return 'skipped';
  if (lg.mode === 'url') { await goto(cdp, lg.url); return 'ok'; }
  if (lg.mode !== 'password') throw new Error('unknown login mode ' + lg.mode);
  await goto(cdp, lg.url);
  const loc0 = await where(cdp);
  if (!(await waitFor(cdp, lg.passSel, 15000))) throw new Error('login form not found (selector for the password field never appeared)');
  if (!(await fill(cdp, lg.userSel, lg.username)) || !(await fill(cdp, lg.passSel, lg.password))) throw new Error('could not fill the login form');
  if (!(await click(cdp, lg.submitSel))) throw new Error('login submit button not found');
  const errs = (lg.errorTexts && lg.errorTexts.length ? lg.errorTexts : ERR_TEXTS).map((s) => s.toLowerCase());
  for (let i = 0; i < 100; i++) {
    await sleep(250);
    let text = ''; try { text = (await pageText(cdp)).toLowerCase(); } catch { continue; }
    if (errs.some((e) => text.includes(e))) return 'failed';
    const loc = await where(cdp);
    const left = loc.host !== loc0.host || loc.path !== loc0.path;
    if (left && !(await exists(cdp, lg.passSel))) {
      return MFA_TEXTS.some((m) => text.includes(m)) ? 'uncertain' : 'ok';
    }
  }
  return 'uncertain';
}

async function runStep(cdp, st, ctx) {
  if (st.goto) {
    let target = st.goto;
    if (target.startsWith('/')) { let o = ''; try { o = await cdp.eval('location.origin'); } catch {} if (o && o !== 'null') ctx.base = o;
      if (!ctx.base) throw new Error('a relative goto needs a page to be open first (use --login org|password, or a full URL)'); target = ctx.base + target; }
    await goto(cdp, target); return; }
  if (st.wait) { if (!(await waitFor(cdp, st.wait, st.timeout || 15000))) throw new Error(`timed out waiting for ${st.wait}`); return; }
  if (st.click) { if (!(await waitFor(cdp, st.click, st.timeout || 15000)) || !(await click(cdp, st.click))) throw new Error(`could not click ${st.click}`); await sleep(st.settle ?? 400); return; }
  if (st.type) { if (!(await waitFor(cdp, st.type.selector, 15000)) || !(await fill(cdp, st.type.selector, st.type.text))) throw new Error(`could not type into ${st.type.selector}`); return; }
  if (st.sleep) { await sleep(st.sleep); return; }
  if (st.assert_text) {
    const want = String(st.assert_text).toLowerCase(); let ok = false; const t0 = Date.now();
    while (Date.now() - t0 < (st.timeout || 8000)) { try { if ((await pageText(cdp)).toLowerCase().includes(want)) { ok = true; break; } } catch {} await sleep(250); }
    ctx.pending.push({ text: st.assert_text, ok });
    if (!ok) ctx.failed = ctx.failed || `assert_text failed: "${st.assert_text}"`;
    return;
  }
  if (st.shot) {
    const s = st.shot; await sleep(s.settle ?? 600);
    const params = { format: 'png' };
    if (s.full) { const m = await cdp.send('Page.getLayoutMetrics'); const c = m.cssContentSize || m.contentSize;
      params.captureBeyondViewport = true; params.clip = { x: 0, y: 0, width: c.width, height: Math.min(c.height, 8000), scale: 1 }; }
    const r = await cdp.send('Page.captureScreenshot', params);
    const file = path.join(ctx.outDir, `${ctx.key}-AC${s.ac}-${String(s.slug).replace(/[^A-Za-z0-9_-]/g, '-')}.png`);
    fs.writeFileSync(file, Buffer.from(r.data, 'base64'));
    const loc = await where(cdp); let title = ''; try { title = await cdp.eval('document.title'); } catch {}
    ctx.shots.push({ file, ac: s.ac, slug: s.slug, desc: s.desc || '', host: loc.host, path: loc.path, title, assertions: ctx.pending.splice(0) });
    return;
  }
  throw new Error('unknown step: ' + JSON.stringify(Object.keys(st)));
}

(async () => {
  let raw = ''; for await (const c of process.stdin) raw += c;
  const job = JSON.parse(raw);
  const res = { type: 'result', ok: false, login: 'skipped', shots: [] };
  let session;
  try {
    session = await launch(job);
    const { cdp } = session;
    res.login = await login(cdp, job.login);
    if (res.login !== 'ok' && res.login !== 'skipped') { emit(res); return; }
    fs.mkdirSync(job.outDir, { recursive: true });
    let origin = ''; try { origin = await cdp.eval('location.origin'); } catch {}
    if (!origin || origin === 'null') origin = '';
    const ctx = { key: job.key, outDir: job.outDir, shots: res.shots, pending: [], failed: null, base: origin };
    for (const [i, st] of (job.steps || []).entries()) {
      try { await runStep(cdp, st, ctx); } catch (e) { res.error = `step ${i + 1} (${Object.keys(st)[0]}): ${e.message}`; break; }
      if (ctx.failed) { res.error = `step ${i + 1}: ${ctx.failed}`; break; }   // never go on to screenshot a failing state
    }
    res.ok = !res.error;
  } catch (e) {
    res.error = e.message; res.code = e.code || null;
  } finally { if (session) session.cleanup(); }
  emit(res);
  process.exit(0);
})();
