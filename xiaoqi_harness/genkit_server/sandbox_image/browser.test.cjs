'use strict';
// Run against the real stdio server with a proxy that serves only local fixtures.
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const {Client} = require('@modelcontextprotocol/sdk/client/index.js');
const {StdioClientTransport} = require('@modelcontextprotocol/sdk/client/stdio.js');
const {permitted} = require('./browser.cjs');
const domains = ['public.example'];
const url = 'http://public.example';
test('reject unrelated hosts, credentials, ports, local URLs and private tokens', () => {
  for (const u of ['file:///etc/hosts','http://localhost','http://127.0.0.1','https://other.example',
    url+':9000',url+'/?access_token=value','https://user:pass@public.example'])
    assert.equal(permitted(u,domains),false);
});
test('official MCP discovery, dynamic page, interaction, attachments and restrictions', async t => {
  // Mirror _run_sandbox: the process runs inside work, output is its sibling.
  const root = fs.mkdtempSync(path.join(os.tmpdir(),'pi-browser-test-'));
  const cwd = path.join(root,'work');
  fs.mkdirSync(cwd);
  fs.mkdirSync(path.join(root,'output'));
  fs.writeFileSync(path.join(root,'input_manifest.json'), JSON.stringify({
    schema_version:1, inputs:[], work_dir:cwd, output_dir:path.join(root,'output'),
  }));
  const unexpected = [];
  const server = http.createServer((req,res) => {
    if (req.headers.host !== 'public.example' || req.method !== 'GET') unexpected.push(req.url);
    res.setHeader('Content-Type','text/html; charset=utf-8');
    if (req.url.endsWith('/login')) return res.end('<input type=password>');
    if (req.url.endsWith('/blank')) return res.end('<p style="opacity:0">hidden</p>');
    if (req.url.endsWith('/private')) { res.statusCode=403; return res.end('private'); }
    res.end('<body style="height:1650px"><h1>真实渲染</h1><button onclick="this.textContent=\'展开成功\'">展开</button><button>删除</button><input type="search"><select><option>All</option><option>Next</option></select><a href="/more">More</a><script>fetch("/post",{method:"POST"})</script>');
  });
  await new Promise(r => server.listen(0,'127.0.0.1',r));
  const client = new Client({name:'pi-tests',version:'1'});
  t.after(async () => {
    await client.close();
    server.close();
    fs.rmSync(root,{recursive:true,force:true});
  });
  await client.connect(new StdioClientTransport({
    command:process.execPath,args:[path.join(__dirname,'browser.cjs')],cwd,
    env:{...process.env,PI_BROWSER_DOMAINS:JSON.stringify(domains),HTTPS_PROXY:'http://127.0.0.1:'+server.address().port},
  }));
  const names = (await client.listTools()).tools.map(t => t.name);
  assert.ok(names.includes('browser_take_screenshot') && names.includes('browser_click'));
  assert.ok(!names.includes('browser_evaluate') && !names.includes('browser_run_code_unsafe'));
  async function call(name,args={}) {
    const result = await client.callTool({name:'browser_'+name,arguments:args});
    return JSON.parse(result.content[0].text);
  }
  assert.equal((await call('evaluate',{function:'()=>0'})).error,'unsafe');
  assert.equal((await call('navigate',{url:'http://localhost'})).error,'blocked');
  const opened = await call('navigate',{url});
  assert.match(opened.view || '',/真实渲染/,JSON.stringify(opened));
  const ref = (label) => opened.view.split('\n').find(line=>line.includes(label)).match(/ref=(e\d+)/)[1];
  const target = ref('展开');
  assert.equal((await call('click',{target:ref('删除')})).error,'unsafe');
  assert.equal((await call('click',{target:'css=body'})).error,'target_missing');
  assert.equal((await call('hover',{target})).error,undefined);
  assert.equal((await call('click',{target})).error,undefined);
  assert.match((await call('snapshot')).view,/展开成功/);
  assert.equal((await call('type',{target:ref('searchbox'),text:'中文'})).error,undefined);
  assert.equal((await call('select_option',{target:ref('combobox'),values:['Next']})).error,undefined);
  assert.equal((await call('press_key',{key:'Enter'})).error,'unsafe');
  assert.equal((await call('press_key',{key:'Home'})).error,undefined);
  assert.deepEqual((await call('tabs',{action:'list'})).view,[{index:0,current:true,url:url+'/'}]);
  assert.equal((await call('tabs',{action:'select',index:0})).error,undefined);
  let count=0;
  async function shot(args={}) {
    const filename='web-'+String(++count).padStart(16,'0')+'.png';
    const result=await call('take_screenshot',{filename,type:'png',scale:'css',...args});
    if (result.error) return result.error;
    assert.equal(result.file,filename);
    const bytes=fs.readFileSync(path.join(root,'output',filename));
    return bytes.readUInt32BE(20);
  }
  assert.equal(await shot(),900);
  assert.ok(await shot({fullPage:true})>900);
  assert.ok(await shot({target:'getByText("真实渲染")'})<900);
  assert.ok(await shot({target:ref('真实渲染')})<900);
  assert.equal(await shot({target:'getByText("不存在")'}),'target_missing');
  assert.equal((await call('click',{target:ref('More')})).source,url+'/more');
  assert.equal((await call('navigate_back')).source,url+'/');
  await call('navigate',{url:url+'/blank'});
  assert.equal(await shot(),'blank');
  for (const route of ['/login','/private']) {
    assert.equal((await call('navigate',{url:url+route})).error,'restricted');
    assert.equal(await shot(),'restricted');
  }
  assert.equal(fs.readdirSync(path.join(root,'output')).length,4);
  assert.equal(fs.existsSync(path.join(cwd,'output')),false);
  assert.deepEqual(unexpected,[]);
});
