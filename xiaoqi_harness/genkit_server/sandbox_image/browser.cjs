'use strict';
// The official server owns the browser tools. π supplies an isolated context,
// restricts the transport and publishes only validated task attachments.
const {createConnection} = require('@playwright/mcp');
const {StdioServerTransport} = require('@modelcontextprotocol/sdk/server/stdio.js');
const {chromium} = require('playwright');
const {execFileSync} = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');

const allowed = {
  browser_navigate: ['url'], browser_navigate_back: [], browser_snapshot: ['target'],
  browser_hover: ['target'], browser_click: ['target'], browser_type: ['target', 'text'],
  browser_select_option: ['target', 'values'], browser_press_key: ['key'],
  browser_wait_for: ['time', 'text'], browser_tabs: ['action', 'index'],
  browser_take_screenshot: ['filename', 'type', 'scale', 'fullPage', 'target'],
};
function permitted(raw, domains) {
  try {
    const u = new URL(raw);
    return ['https:', 'http:'].includes(u.protocol) && !u.port && !u.hash.includes('=') &&
      !u.username && !u.password && domains.includes(u.hostname) &&
      ![...u.searchParams.keys()].some(k => /^(?:.*token|auth|session|signature|password|api[_-]?key|secret)$/i.test(k));
  } catch { return false; }
}
const result = data => ({content:[{type:'text', text:JSON.stringify(data)}], isError:!!data.error});
const invalid = reason => { throw new Error(reason); };
const errors = new Set(['blocked','restricted','blank','too_large','target_missing','timeout','load_failed','unsafe']);
const reason = e => errors.has(e.message) ? e.message : 'load_failed';

class BrowserTransport extends StdioServerTransport {
  constructor(runtime) {
    super();
    this.runtime = runtime;
    this.pending = new Map();
    this.outputDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-mcp-'));
    this.blocked = 0;
    this.status = new WeakMap();
  }

  async createContext() {
    const {executable, proxy, domains} = this.runtime;
    if (!proxy || !domains.length) invalid('blocked');
    this.browser = await chromium.launch({
      executablePath:executable, proxy:{server:proxy, bypass:'<-loopback>'},
      args:['--disable-quic','--disable-background-networking','--disable-dev-shm-usage',
        '--force-webrtc-ip-handling-policy=disable_non_proxied_udp','--renderer-process-limit=2'],
      timeout:12000,
    });
    this.context = await this.browser.newContext({
      acceptDownloads:false, serviceWorkers:'block', permissions:[],
      viewport:{width:1280, height:900}, locale:'zh-CN',
    });
    let requests = 0;
    await this.context.routeWebSocket('**/*', socket => socket.close());
    await this.context.route('**/*', route => {
      const r = route.request();
      if (++requests > 500 || !permitted(r.url(), domains) ||
          !['GET','HEAD'].includes(r.method()) || ['media','eventsource'].includes(r.resourceType())) {
        ++this.blocked;
        return route.abort();
      }
      const headers = {...r.headers()};
      for (const key of ['authorization','cookie','referer','proxy-authorization']) delete headers[key];
      return route.continue({headers});
    });
    this.context.on('page', page => {
      this.page = page;
      page.on('response', r => {
        if (r.request().isNavigationRequest() && r.frame() === page.mainFrame()) this.status.set(page,r.status());
      });
    });
    return this.context;
  }

  async checkPage(full) {
    const page = this.page;
    if (!page || !permitted(page.url(), this.runtime.domains)) invalid('blocked');
    const status = this.status.get(page);
    if ([401,403,407,429].includes(status)) invalid('restricted');
    if (status >= 400) invalid('load_failed');
    const state = await page.evaluate(() => {
      const text = document.body?.innerText.trim().slice(0,600) || '';
      const login = !!document.querySelector('input[type="password"]:not([hidden]),iframe[src*="captcha"]') ||
        /^(?:登录|注册|sign in|log in|just a moment|安全验证|访问受限|access denied|验证码|人机验证)(?:\b|$|[ ·\-|])/i.test(document.title) ||
        /请先登录|登录后(?:方可|才能|继续)|验证您是真人|verify (?:you are|that you are) human|enable javascript and cookies to continue|sign in to continue/i.test(text);
      const rendered = [...document.querySelectorAll('img,svg,canvas,video,input')].some(e =>
        e.getBoundingClientRect().width > 16 && (e.tagName !== 'IMG' || e.naturalWidth));
      return {login, blank:!text && !rendered, width:document.documentElement.scrollWidth,
        height:document.documentElement.scrollHeight};
    });
    if (state.login) invalid('restricted');
    if (state.blank) invalid('blank');
    if (full && (state.width > 2048 || state.height > 8192)) invalid('too_large');
  }

  async authorize({name, arguments:a = {}}) {
    if (!Object.hasOwn(allowed,name) || Object.keys(a).some(k => !allowed[name].includes(k))) invalid('unsafe');
    if (name === 'browser_navigate') {
      if (!permitted(a.url,this.runtime.domains)) invalid('blocked');
      this.blocked = 0;
      return;
    }
    if (!this.page) invalid('blocked');
    if (name === 'browser_tabs') {
      if (a.action !== 'list' && !(a.action === 'select' && Number.isInteger(a.index) &&
          this.context.pages()[a.index])) invalid('unsafe');
      return;
    }
    if (name === 'browser_navigate_back') return;
    if (name !== 'browser_wait_for') await this.checkPage(a.fullPage);
    if (name === 'browser_take_screenshot') {
      if (!/^web-[a-f0-9]{16}\.png$/.test(a.filename) || a.type !== 'png' || a.scale !== 'css') invalid('unsafe');
      if (a.target?.startsWith('getByText(')) {
        const text = JSON.parse(a.target.slice(10,-1));
        if (typeof text !== 'string' || !text.trim() || text.length > 120 ||
            a.target !== 'getByText('+JSON.stringify(text)+')' ||
            await this.page.getByText(text).count() !== 1) invalid('target_missing');
        return;
      }
    }
    if (name === 'browser_wait_for' && !(a.time > 0 && a.time <= 5)) invalid('unsafe');
    if (name === 'browser_press_key' && !['PageDown','PageUp','Home','End','Escape'].includes(a.key)) invalid('unsafe');
    if (a.target !== undefined && !/^e\d+$/.test(a.target)) invalid('target_missing');
    if (!['browser_click','browser_type','browser_select_option'].includes(name)) return;
    if (!a.target) invalid('target_missing');
    const item = this.page.locator('aria-ref='+a.target);
    if (await item.count() !== 1) invalid('target_missing');
    const safe = await item.evaluate((el, action) => {
      const label = [el.textContent, el.getAttribute('aria-label'), el.getAttribute('title'), el.value].join(' ');
      if (action === 'browser_type') return el.matches('input[type="search"],input[role="searchbox"],[role="search"] input[type="text"]');
      if (action === 'browser_select_option') return el.matches('select') && !el.closest('form:not([role="search"])');
      if (el.closest('form,input,textarea,[contenteditable="true"],[download]') ||
          /购买|支付|下单|提交|保存|发布|删除|发送|授权|登录|注册|同意|订阅|退出|关注|\b(buy|pay|order|submit|save|post|publish|delete|send|authorize|log ?in|sign ?in|accept|subscribe|logout|follow)\b/i.test(label)) return false;
      return !!el.closest('a[href],button,summary,[role="button"],[role="tab"],[role="link"],[role="menuitem"]');
    },name);
    if (!safe) invalid('unsafe');
  }

  async start() {
    const receive = this.onmessage;
    this.onmessage = async message => {
      if (message.method === 'tools/call') {
        try {
          if (this.pending.size) invalid('unsafe');
          this.pending.set(message.id,message.params);
          await this.authorize(message.params);
          if (message.params.name === 'browser_take_screenshot') {
            const a = message.params.arguments;
            message = {...message,params:{...message.params,arguments:{...a,filename:path.join(this.outputDir,a.filename)}}};
          }
        } catch (e) {
          this.pending.delete(message.id);
          return super.send({id:message.id,jsonrpc:'2.0',result:result({error:reason(e)})});
        }
      }
      receive(message);
    };
    await super.start();
  }

  async finish(params, response) {
    const {name,arguments:a = {}} = params;
    const raw = response?.content?.map(c => c.text || '').join('\n') || '';
    if (!response || response.isError) {
      if (/timeout/i.test(raw)) invalid('timeout');
      if (/ref |target|locator/i.test(raw)) invalid('target_missing');
      invalid('load_failed');
    }
    if (name === 'browser_tabs' && a.action === 'select') this.page = this.context.pages()[a.index];
    if (name === 'browser_navigate') await this.page.waitForLoadState('networkidle',{timeout:2000}).catch(()=>{});
    await this.checkPage(a.fullPage);
    const source = this.page.url();
    if (name === 'browser_tabs') {
      const tabs = this.context.pages().flatMap((p,index) =>
        permitted(p.url(),this.runtime.domains) ? [{index,current:p===this.page,url:p.url()}] : []);
      return {source,view:tabs};
    }
    if (name === 'browser_take_screenshot') {
      const tmp = path.join(this.outputDir,a.filename);
      if (fs.statSync(tmp).size > 5 * 1024 * 1024) invalid('too_large');
      const check = 'from PIL import Image; import sys; im=Image.open(sys.argv[1]); print(int(im.format=="PNG" and im.width<=2048 and im.height<=8192 and any(b-a>8 for a,b in im.convert("RGB").getextrema())))';
      if (execFileSync(this.runtime.python,['-c',check,tmp],{timeout:4000}).toString().trim() !== '1') invalid('blank');
      fs.copyFileSync(tmp,path.join(this.runtime.output,a.filename),fs.constants.COPYFILE_EXCL);
      fs.unlinkSync(tmp);
      return {source, file:a.filename, partial:this.blocked > 0};
    }
    // Never return code, internal paths or browser console diagnostics.
    const view = raw.split(/^### Snapshot(?: r\d+)?\s*$/m).slice(1)
      .map(v => v.split(/^### /m)[0].trim()).map(part => {
        const file = part.match(/^- \[Snapshot\]\([^\r\n]*[\\/](page-[0-9TZ.-]+\.yml)\)$/)?.[1];
        if (!file) return part;
        const checked = path.join(this.outputDir,file);
        if (fs.statSync(checked).size > 4*1024*1024) invalid('too_large');
        return fs.readFileSync(checked,'utf8');
      }).join('\n').slice(0,12000);
    return {source,view};
  }

  async send(message) {
    if (message.result?.tools) message.result.tools = message.result.tools.filter(t => Object.hasOwn(allowed,t.name));
    const params = this.pending.get(message.id);
    if (params) {
      try {
        message = {id:message.id,jsonrpc:'2.0',result:result(await this.finish(params,message.result))};
      } catch(e) {
        message = {id:message.id,jsonrpc:'2.0',result:result({error:reason(e)})};
      } finally { this.pending.delete(message.id); }
    }
    return super.send(message);
  }
}

async function main() {
  // The runner starts us in work, not the workspace root. Only publish into
  // the runner's designated artifact directory, never a process-relative one.
  const manifest = JSON.parse(fs.readFileSync(path.resolve('..','input_manifest.json'),'utf8'));
  if (path.resolve(manifest.work_dir) !== process.cwd() || !path.isAbsolute(manifest.output_dir) ||
      !fs.statSync(manifest.output_dir).isDirectory()) invalid('blocked');
  const transport = new BrowserTransport({
    domains:JSON.parse(process.env.PI_BROWSER_DOMAINS), proxy:process.env.HTTPS_PROXY,
    executable:process.platform === 'win32' ? process.env.PI_TEST_BROWSER : '/usr/bin/chromium-headless-shell',
    python:process.platform === 'win32' ? 'python' : 'python3', output:manifest.output_dir,
  });
  const server = await createConnection({
    webmcp:false, codegen:'none', imageResponses:'omit', ignoreRoots:true,
    outputDir:transport.outputDir, snapshot:{mode:'full'}, timeouts:{action:5000,navigation:18000},
  }, () => transport.createContext());
  process.stdin.on('end',async () => {
    await transport.browser?.close();
    await server.close();
    fs.rmSync(transport.outputDir,{recursive:true,force:true});
  });
  await server.connect(transport);
}
module.exports = {permitted};
if (require.main === module) main().catch(() => process.exit(1));
