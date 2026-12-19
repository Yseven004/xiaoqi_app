'use strict';
// Run with Node, playwright-core 1.58.2, a headless Chromium and Python/Pillow.
// This proxy only serves in-memory fixtures. It never forwards a request.
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const {capture, permitted} = require('./capture.cjs');
const domains = ['public.example'];
const target = 'http://public.example';
test('reject unrelated hosts, credentials, ports, local URLs and private tokens', () => {
  for (const u of ['file:///etc/hosts','http://localhost','http://127.0.0.1','https://other.example',
    target+':9000',target+'/?access_token=value','https://user:pass@public.example'])
    assert.equal(permitted(u, domains),false);
});
test('render dynamic content, crop, full page, login and empty page', async t => {
  const output = fs.mkdtempSync(path.join(os.tmpdir(),'pi-browser-'));
  const unexpected = [];
  const server = http.createServer((req, res) => {
    if (req.headers.host !== 'public.example' || req.method !== 'GET') unexpected.push(req.url);
    res.setHeader('Content-Type','text/html; charset=utf-8');
    if (req.url.endsWith('/login')) return res.end('<input type=password>');
    if (req.url.endsWith('/blank')) return res.end('<p style="opacity:0">hidden</p>');
    res.end('<body style="height:1650px"><script>document.body.innerHTML="<h1>真实渲染</h1>";fetch("/post",{method:"POST"});</script>');
  });
  await new Promise(r => server.listen(0,'127.0.0.1',r));
  t.after(() => {
    server.close();
    for (const file of fs.readdirSync(output)) fs.unlinkSync(path.join(output,file));
    fs.rmdirSync(output);
  });
  const runtime = {proxy:'http://127.0.0.1:'+server.address().port,
    executable: process.env.PI_TEST_BROWSER || '/usr/bin/chromium-headless-shell',
    python:process.platform === 'win32'?'python':'python3',output};
  let n = 0;
  for (const mode of ['viewport','full','section','login','blank']) {
    const file = 'web-'+String(++n).padStart(16,'0')+'.png';
    const ok = n <= 3;
    const result = await capture({url:target+'/'+mode,section:'真实渲染',mode:ok?mode:'viewport',file},domains,runtime);
    if (!ok) {
      assert.equal(result,n===4?'restricted':'blank');
      assert.equal(fs.existsSync(path.join(output,file)),false);
    } else {
      assert.equal(result,'partial');
      const png = fs.readFileSync(path.join(output,file));
      assert.equal(png.readUInt32BE(16),1280);
      const height = png.readUInt32BE(20);
      assert.ok(n===1 ? height===900 : n===2 ? height>900 : height<900);
    }
  }
  assert.deepEqual(unexpected,[]);
});
