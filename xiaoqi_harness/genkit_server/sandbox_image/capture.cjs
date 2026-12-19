'use strict';
// Only the fixed runner command supplies these options. The browser has no
// account profile, workspace inputs, host binding, or direct network route.
const {chromium} = require('playwright-core');
const {execFileSync} = require('node:child_process');
const fs = require('node:fs');

function permitted(raw, domains) {
  try {
    const u = new URL(raw);
    return ['https:', 'http:'].includes(u.protocol) && !u.port &&
      !u.username && !u.password && domains.includes(u.hostname) &&
      ![...u.searchParams.keys()].some(k => /^(?:.*token|auth|session|signature|password|api[_-]?key|secret)$/i.test(k));
  } catch { return false; }
}

async function capture({url, section, mode, file}, domains, runtime) {
  if (!permitted(url, domains) || !/^web-[a-f0-9]{16}\.png$/.test(file) ||
      !['viewport', 'full', 'section'].includes(mode) || !runtime.proxy) return 'blocked';
  const browser = await chromium.launch({
    executablePath: runtime.executable,
    proxy: {server: runtime.proxy, bypass: '<-loopback>'},
    args: ['--disable-quic','--disable-background-networking','--disable-dev-shm-usage',
      '--force-webrtc-ip-handling-policy=disable_non_proxied_udp','--renderer-process-limit=2'],
    timeout: 10000,
  });
  try {
    const context = await browser.newContext({
      acceptDownloads: false, serviceWorkers: 'block', permissions: [],
      viewport: {width: 1280, height: 900}, locale: 'zh-CN',
    });
    let requests = 0;
    let blocked = 0;
    await context.routeWebSocket('**/*', socket => socket.close());
    await context.route('**/*', async route => {
      const r = route.request();
      if (++requests > 160 || !permitted(r.url(), domains) ||
          !['GET','HEAD'].includes(r.method()) || ['media','eventsource'].includes(r.resourceType())) {
        ++blocked;
        return route.abort();
      }
      const headers = {...r.headers()};
      for (const key of ['authorization','cookie','referer','proxy-authorization']) delete headers[key];
      return route.continue({headers});
    });
    const page = await context.newPage();
    context.on('page', extra => { if (extra !== page) extra.close().catch(() => {}); });
    page.on('dialog', d => d.dismiss().catch(() => {}));
    page.setDefaultTimeout(4500);
    const response = await page.goto(url, {waitUntil:'domcontentloaded', timeout:19000});
    if (!response || !permitted(page.url(), domains)) return 'blocked';
    if ([401,403,407,429].includes(response.status())) return 'restricted';
    if (!response.ok()) return 'load_failed';
    await page.waitForLoadState('networkidle', {timeout: 2500}).catch(() => {});
    await page.evaluate(() => Promise.race([document.fonts.ready, new Promise(r => setTimeout(r, 1200))]));
    const state = await page.evaluate(() => {
      const body = document.body;
      const text = body?.innerText.trim().slice(0, 600) || '';
      const title = document.title;
      const login = !!document.querySelector('input[type="password"]:not([hidden]),iframe[src*="captcha"]') ||
        /^(?:登录|注册|sign in|log in|just a moment|安全验证|访问受限|access denied|验证码|人机验证)(?:\b|$|[ ·\-|])/i.test(title) ||
        /请先登录|登录后(?:方可|才能|继续)|验证您是真人|verify (?:you are|that you are) human|enable javascript and cookies to continue|sign in to continue/i.test(text);
      const rendered = [...document.querySelectorAll('img,svg,canvas')].some(e =>
        e.getBoundingClientRect().width > 16 && (e.tagName !== 'IMG' || e.naturalWidth));
      return {login, blank: !text && !rendered, width: document.documentElement.scrollWidth,
        height: document.documentElement.scrollHeight};
    });
    if (state.login) return 'restricted';
    if (state.blank) return 'blank';
    const options = {type:'png', animations:'disabled', caret:'hide', timeout:6000};
    let bytes;
    if (mode === 'section') {
      if (!section || section.length > 120) return 'section_missing';
      const target = page.getByText(section, {exact:false}).filter({visible:true});
      if (await target.count() !== 1) return 'section_missing';
      await target.scrollIntoViewIfNeeded();
      const bounds = await target.boundingBox();
      if (!bounds) return 'section_missing';
      const y = Math.max(0, Math.min(540, bounds.y - 130));
      bytes = await page.screenshot({...options, clip:{x:0,y,width:1280,height:Math.min(900-y,Math.max(360,bounds.height+260))}});
    } else {
      if (mode === 'full' && (state.width > 2048 || state.height > 8192)) return 'too_large';
      bytes = await page.screenshot({...options, fullPage: mode === 'full'});
    }
    if (!permitted(page.url(), domains)) return 'blocked';
    if (bytes.length > 5 * 1024 * 1024) return 'too_large';
    // Check actual pixels as pages with invisible text may still be blank.
    const check = 'from PIL import Image; import sys,io; im=Image.open(io.BytesIO(sys.stdin.buffer.read())); print(int(im.width<=2048 and im.height<=8192 and any(b-a>8 for a,b in im.convert("RGB").getextrema())))';
    if (execFileSync(runtime.python, ['-c',check],{input:bytes,timeout:3500}).toString().trim() !== '1') return 'blank';
    fs.writeFileSync(runtime.output + '/' + file, bytes, {flag:'wx'});
    return blocked ? 'partial' : 'ok';
  } finally { await browser.close(); }
}

module.exports = {capture, permitted};
if (require.main === module) {
  capture(JSON.parse(process.argv[2]), JSON.parse(process.argv[3]), {
    proxy:process.env.HTTPS_PROXY, executable:'/usr/bin/chromium-headless-shell',
    python:'python3', output:'/workspace/output',
  }).then(status => console.log(status)).catch(e =>
    console.log(e.name === 'TimeoutError' ? 'timeout' : 'load_failed'));
}
