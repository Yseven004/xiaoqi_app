import 'dart:convert';
import 'dart:io';

import 'package:pi_resources/documents.dart';
import 'package:shelf/shelf.dart';

const _policy = {
  'content-security-policy':
      "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'",
  'referrer-policy': 'no-referrer',
  'x-content-type-options': 'nosniff',
  'cache-control': 'public, max-age=0, must-revalidate',
};
String _e(String value) => const HtmlEscape().convert(value);
Response agentDocumentResponse(String id) {
  Response asset(Object body, String type) => Response.ok(
    body,
    headers: {
      ..._policy,
      'content-type': type,
      'cache-control': 'public, max-age=86400',
    },
  );
  if (id == '$edition.css') return asset(_css, 'text/css; charset=utf-8');
  if (id == '$edition.js') return asset(_js, 'text/javascript; charset=utf-8');
  if (const ['PiDoc-Regular.otf', 'PiDoc-Bold.otf', 'OFL.txt'].contains(id)) {
    final file = File('pi_resources/fonts/$id');
    if (!file.existsSync()) return Response.notFound('资源暂不可用');
    return asset(
      file.openRead(),
      id.endsWith('otf') ? 'font/otf' : 'text/plain; charset=utf-8',
    );
  }
  final a = documents.where((x) => x.id == id).firstOrNull;
  final missing = id.isNotEmpty && a == null;
  final title = missing ? '未找到文章' : a?.heading ?? 'Agent 系统组件';
  final body = StringBuffer(
    '''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_e(title)} · π</title><link rel="stylesheet" href="/docs/$edition.css"><script src="/docs/$edition.js" defer></script>
<header><a href="/docs/">‹　Agent 系统组件</a><div><button class="js" id="night" aria-pressed="false">暗夜模式</button><span class="js sharing"><button id="share" aria-expanded="false" aria-controls="share-links">分享</button>
<span id="share-links" hidden>${a == null ? '' : '<button data-copy="article">复制整篇链接</button><button data-copy="chapter">复制本节链接</button>'}<button data-copy="collection">复制合集链接</button></span></span><button class="js" id="print">打印</button></div></header>
<div id="feedback" role="status"></div>''',
  );
  if (missing) {
    body.write('<main><h1>未找到文章</h1><a href="/docs/">返回全部文档</a></main>');
  } else if (a == null) {
    body.write('<main><h1>Agent 系统组件</h1><ol>');
    for (final doc in documents) {
      body.write(
        '<li><a href="${doc.path()}">${_e(doc.title)} <span>›</span><small>${_e(doc.summary)}</small></a></li>',
      );
    }
    body.write('</ol></main>');
  } else {
    body.write(
      '''<main class="paper"><article><h1 id="abstract">${_e(title)}</h1><p><b>摘要　</b>${_e(a.abstract)}</p>''',
    );
    var n = 0, fig = 0;
    final nav = StringBuffer('<a href="#abstract">摘要</a>');
    for (final section in a.sections) {
      final sid = section.id;
      nav.write('<a href="#$sid">${_e(section.title)}</a>');
      body.write(
        '<h2 id="$sid"><a href="#$sid">${++n}　${_e(section.title)}</a></h2>',
      );
      for (final (i, p) in section.paragraphs.indexed) {
        body.write('<p id="$sid-p$i">${_e(p)}');
        if (i == section.paragraphs.length - 1 && section.cite != null) {
          final c = section.cite!;
          body.write(
            '　<small>参阅</small> <a class="source" rel="noopener noreferrer" target="_blank" href="${_e(c.url)}">◎ ${_e(c.name)}</a>',
          );
        }
        body.write('</p>');
      }
      if (section.figure case final d?) body.write(_diagram(d, ++fig));
      if (section.practice case final e?)
        body.write(
          '''<section><h3>练习与模板</h3><small>本地模拟 · 不会调用真实工具</small>
    <p>${_e(e.prompt)}</p><div class="exercise js" data-sample="${_e(e.sample)}" data-good="${_e(e.answer)}" data-bad="${_e(e.error)}">
    <input aria-label="输入答案" placeholder="输入答案" autocomplete="off"><button data-action="check">检查结果</button><button data-action="sample">填入示例</button><button data-action="clear">重置</button><output aria-live="polite"></output></div>
    <button class="copy js">复制模板</button><pre><code>${_e(e.template)}</code></pre></section>''',
        );
    }
    body.write(
      '<footer><p><b>实现依据</b>　${_e(a.sources)}。</p><a href="/docs/">全部文档</a> · π · $edition　<a href="/docs/OFL.txt">字体许可</a></footer></article><nav aria-label="目录">$nav</nav></main>',
    );
  }
  return Response(
    missing ? 404 : 200,
    body: '$body</html>',
    headers: {..._policy, 'content-type': 'text/html; charset=utf-8'},
  );
}

const _css = r'''
@font-face{font-family:PiDoc;src:url(PiDoc-Regular.otf);font-display:swap}
@font-face{font-family:PiDoc;src:url(PiDoc-Bold.otf);font-weight:700;font-display:swap}
:root{color-scheme:light;--bg:white;--ink:#181a20;--muted:#637080;--link:#215ab4;--tint:#f2f4f7;--line:#dee3ea}
:root.night{color-scheme:dark;--bg:#181b20;--ink:#eef2f7;--muted:#b0bdcc;--link:#90baff;--tint:#262b33;--line:#393f49}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.65 system-ui,sans-serif}
header{position:sticky;top:0;z-index:2;background:var(--bg);display:flex;align-items:center;justify-content:space-between;padding:10px 4vw;border-bottom:1px solid var(--line);gap:4px;flex-wrap:wrap}
header a,h2 a,li a{color:inherit;text-decoration:none}a{color:var(--link);text-underline-offset:.2em}a:hover{text-decoration:underline}
main{max-width:800px;margin:54px auto 120px;padding:0 24px}
.paper{max-width:1070px;display:grid;grid-template-columns:minmax(0,740px) minmax(170px,1fr);gap:68px}
article{font:18px/1.98 PiDoc,serif;overflow-wrap:anywhere}
h1,h2{line-height:1.4;scroll-margin-top:80px}h1{font-size:2em;margin:0 0 24px}h2{font-size:1.35em;margin:40px 0 12px}p{margin:0 0 16px}
.source{text-decoration:none;white-space:nowrap}small,footer,figcaption{color:var(--muted);font:14px/1.75 system-ui,sans-serif}
footer{margin-top:48px;border-top:1px solid var(--line);padding-top:18px;overflow-wrap:anywhere}nav{align-self:start;position:sticky;top:80px;padding:8px 0;max-height:88vh;overflow:auto}
nav a{display:block;text-decoration:none;color:var(--muted);border-left:2px solid var(--line);padding:8px 16px;font-size:15px}
nav a[aria-current]{color:var(--ink);border-color:currentColor}ol{padding:0;list-style:none}li a{display:block;padding:14px 0;font-weight:600}li span{float:right}li small,output{display:block}
button,input{font:inherit;color:inherit;border:0;border-radius:8px;padding:8px 12px;background:var(--tint);margin:2px;max-width:100%}button,summary{cursor:pointer}button:hover,button[aria-pressed=true]{color:var(--link)}
button:focus-visible,a:focus-visible,summary:focus-visible{outline:2px solid var(--link)}header button{background:none;font-size:14px}
figure{margin:24px 0;text-align:center}svg{display:block;width:100%;fill:currentColor}svg text{text-anchor:middle;font-size:18px}svg rect{fill:var(--tint)}svg path{stroke:currentColor;stroke-width:1.6;fill:none}.lane,.reply path{stroke-dasharray:6 5}.lane{opacity:.3}.reply{color:var(--link)}.dim{opacity:.22}
details,section{font:15px/1.8 system-ui,sans-serif}summary{color:var(--link);padding:8px}.stage{display:block;width:100%;text-align:left}section{margin:24px 0}pre{white-space:pre-wrap;background:var(--tint);padding:18px;border-radius:8px;font:14px/1.7 monospace;overflow-wrap:anywhere}
output{margin:12px 0;color:var(--link)}.js{display:none}.enabled .js{display:inline-block}#feedback:not(:empty){position:fixed;z-index:3;bottom:20px;left:50%;transform:translateX(-50%);background:var(--ink);color:var(--bg);padding:8px 18px;border-radius:8px;overflow-wrap:anywhere}
.sharing{position:relative}#share-links{position:absolute;z-index:4;top:100%;right:0;white-space:nowrap;padding:6px;background:var(--bg);border:1px solid var(--line);border-radius:14px;box-shadow:0 8px 32px #0001}
#share-links button{display:block;padding:12px 18px;min-width:150px;text-align:left}#share-links button:hover{background:var(--tint)}
@media(max-width:840px){main{margin-top:28px;padding:0 20px}.paper{display:block}nav{display:none}article{font-size:16.5px;line-height:1.9}h1{font-size:1.8em}#print{display:none}header button{padding:8px 6px}}
@media print{header,nav,details,.enabled .js{display:none}.paper{display:block}figure,pre{break-inside:avoid}}
''';

const _js = r'''
const $=s=>document.querySelector(s), all=s=>[...document.querySelectorAll(s)];
const root=document.documentElement;
root.classList.add('enabled');
function theme(v){root.classList.toggle('night',v);$('#night').setAttribute('aria-pressed',String(v))}
try{theme(localStorage.getItem('pi-doc-theme')==='night')}catch{}
$('#night').onclick=()=>{theme(!root.classList.contains('night'));try{localStorage.setItem('pi-doc-theme',root.classList.contains('night')?'night':'day')}catch{}};
$('#print').onclick=()=>window.print();
let notice;
function say(v){clearTimeout(notice);$('#feedback').textContent=v;notice=setTimeout(()=>$('#feedback').textContent='',3800)}
async function copy(value){try{await navigator.clipboard.writeText(value);say('已复制')}catch{window.prompt('请手动复制',value)}}
const links=all('nav a');
let active,pinned,topAtClick;
function pin(target){
 pinned=links.find(a=>a.hash==='#'+target.id);
 topAtClick=scrollY;
}
function mark(){active=links.filter(a=>document.getElementById(a.hash.slice(1)).getBoundingClientRect().top<110).pop()||links[0];
 if(innerHeight+scrollY>=document.body.scrollHeight-2&&scrollY>0)active=links.at(-1);
 if(pinned&&Math.abs(topAtClick-scrollY)<2)active=pinned;else pinned=null;
 links.forEach(a=>a===active?a.setAttribute('aria-current','location'):a.removeAttribute('aria-current'))}
function locate(){if(!location.hash)return;
 const target=document.getElementById(location.hash.slice(1));
 if(target&&links.some(a=>a.hash===location.hash)){target.scrollIntoView();pin(target);mark()}else{scrollTo(0,0);say('该章节已变更，已返回文章开头')}}
addEventListener('hashchange',locate);addEventListener('scroll',mark,{passive:true});mark();document.fonts.ready.then(()=>{locate();mark()});
const share=$('#share'),menu=$('#share-links');
function toggleShare(open){
 menu.hidden=!open;share.setAttribute('aria-expanded',String(open));
 if(open)menu.querySelector('button').focus();
}
share.onclick=()=>toggleShare(menu.hidden);
document.addEventListener('click',ev=>{if(!ev.target.closest('.sharing'))toggleShare(false)});
document.addEventListener('keydown',ev=>{if(ev.key==='Escape'&&!menu.hidden){toggleShare(false);share.focus()}});
menu.addEventListener('focusout',e=>{if(e.relatedTarget&&!e.relatedTarget.closest('.sharing'))toggleShare(false)});
all('[data-copy]').forEach(btn=>btn.onclick=()=>{
 const what=btn.dataset.copy;
 const href=location.origin+(what==='collection'?'/docs/':location.pathname)+(what==='chapter'&&active?active.hash:'');
 toggleShare(false);share.focus();copy(href);
});
all('figure').forEach(f=>{const steps=[...f.querySelectorAll('.step')],buttons=[...f.querySelectorAll('.stage')];
 const highlight=i=>{steps.forEach((s,n)=>s.classList.toggle('dim',i>=0&&i!==n));buttons.forEach((b,n)=>b.setAttribute('aria-pressed',String(n===i)))};
 buttons.forEach((b,i)=>b.onclick=()=>highlight(b.getAttribute('aria-pressed')==='true'?-1:i));f.querySelector('details').ontoggle=e=>{if(!e.target.open)highlight(-1)}});
all('.copy').forEach(b=>b.onclick=()=>copy(b.nextElementSibling.textContent));
all('.exercise').forEach(e=>{const field=e.querySelector('input'),out=e.querySelector('output'),d=e.dataset;field.oninput=()=>out.value='';
 e.onclick=ev=>{const action=ev.target.dataset.action;if(!action)return;
 if(action==='check'){out.value=field.value.trim()===d.sample?d.good:d.bad;return}
 field.value=action==='sample'?d.sample:'';out.value=''}});
''';

String _diagram(Diagram d, int fig) {
  final out = StringBuffer(
    '<figure><svg viewBox="0 0 660 348" role="img" aria-label="${_e(d.caption)}">',
  );
  int x(int k) => 72 + 258 * k;
  for (final (i, name) in d.lanes.indexed) {
    out.write(
      '<rect x="${x(i) - 68}" width="136" height="40" rx="3"/><text x="${x(i)}" y="27">${_e(name)}</text><path class="lane" d="M${x(i)} 46V344"/>',
    );
  }
  for (final (i, step) in d.steps.indexed) {
    final y = 92 + (238 * i / (d.steps.length - 1)).round(),
        a = x(step.$1),
        b = x(step.$2),
        delta = 11 * (b - a).sign;
    out.write(
      '''<g class="step ${i >= d.steps.length - 2 ? 'reply' : ''}"><text x="${(a + b) / 2}" y="${y - 13}">${_e(step.$3)}</text><path d="M$a $y H$b"/><polygon points="$b,$y ${b - delta},${y - 6} ${b - delta},${y + 6}"/></g>''',
    );
  }
  out.write(
    '</svg><figcaption>图 $fig　${_e(d.caption)}</figcaption><details><summary>逐步查看</summary>',
  );
  for (final (i, step) in d.steps.indexed) {
    out.write(
      '<button class="stage" aria-pressed="false">${i + 1}　${_e(d.lanes[step.$1])} → ${_e(d.lanes[step.$2])}　${_e(step.$3)}</button>',
    );
  }
  return '$out</details></figure>';
}
