import 'package:shelf/shelf.dart';

// The homepage is part of the server binary. It never reads an account,
// query parameters, remote assets or the OAuth session.
Response appHomepage(Request _) => Response.ok(
  _html,
  headers: const {
    'content-type': 'text/html; charset=utf-8',
    'cache-control': 'public, max-age=3600',
    'content-security-policy':
        "default-src 'none'; style-src 'unsafe-inline'; img-src data:; "
        "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    'referrer-policy': 'no-referrer',
    'x-content-type-options': 'nosniff',
  },
);

const _html = r'''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>π · AI 阅读与学习伙伴</title>
<meta name="description" content="用 π 阅读书籍、理解原文、整理笔记。了解如何连接其他应用、确认访问权限和断开连接。">
<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Cpath fill='%23ffdb64' stroke='%23232124' stroke-width='3' stroke-linejoin='round' d='M12 2h8v7h3v3h7v8h-7v3h-3v7h-8v-7H9v-3H2v-8h7V9h3z'/%3E%3C/svg%3E">
<style>
:root {
  color-scheme: light dark;
  --paper: #fff;
  --ink: #242327;
  --muted: #5c5b60;
  --line: #e6e5e6;
  --accent: #ffdc6b;
}
@media (prefers-color-scheme: dark) {
  :root { --paper: #1d1c20; --ink: #fcf9f3; --muted: #c3c0c5; --line: #414045 }
}
* { box-sizing: border-box }
body {
  margin: 0;
  background: var(--paper);
  color: var(--ink);
  font: 1rem/1.75 "PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", sans-serif;
  -webkit-text-size-adjust: 100%;
}
::selection { background: var(--accent); color: #242327 }
main {
  max-width: 44rem;
  margin: auto;
  padding: clamp(3rem, 10vh, 8rem) clamp(1.4rem, 6vw, 2.5rem) 4rem;
}
header { text-align: center }
.reader { display: block; width: min(14rem, 57vw); margin: auto; height: auto }
h1 {
  font: 500 clamp(2.35rem, 7vw, 3.35rem)/1.3 "Songti SC", "Noto Serif CJK SC", SimSun, serif;
  margin: 1.25rem 0 .75rem;
}
i { position: relative; font: italic 1.27em/1 Georgia, "Times New Roman", serif }
i svg { position: absolute; width: 120%; bottom: -.01em; left: -8%; z-index: -1 }
p { margin: 0; color: var(--muted) }
header p { font-size: 1.06rem; text-wrap: balance }
.narrow { display: none }
section { margin-top: clamp(3.2rem, 8vh, 5.5rem) }
h2 { display: flex; align-items: center; gap: .55rem; font-size: 1.28rem; margin: 0 0 .8rem }
h2 svg { width: 1.15rem; height: 1.35rem; flex: none }
details { border-top: 1px solid var(--line) }
details:last-of-type { border-bottom: 1px solid var(--line) }
summary {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 1rem;
  list-style: none;
  cursor: pointer;
  padding: 1.03rem 0;
  font-weight: 500;
}
summary::-webkit-details-marker { display: none }
summary:focus-visible { outline: 2px solid currentColor; outline-offset: 4px }
summary svg { flex: none; width: 1.1rem; height: 1.1rem; margin-right: .2rem; color: var(--muted) }
details[open] .vertical { display: none }
details p { padding: 0 1.75rem 1.25rem 0; font-size: .96rem }
@media (hover: hover) {
  summary:hover { text-decoration: underline; text-decoration-color: var(--accent); text-underline-offset: .4em; text-decoration-thickness: 2px }
}
@media (max-width: 34rem) {
  header p { font-size: 1rem; max-width: 21em; margin: auto }
  .narrow { display: inline }
  details p { padding-right: 0 }
}
</style>
</head>
<body>
<main>
<header>
  <svg class="reader" viewBox="0 0 260 164" width="260" height="164" aria-hidden="true">
    <g fill="none" stroke="#232125" stroke-linejoin="round" stroke-linecap="round">
      <path d="M32 146h12m9 0h153m9 0h11" stroke="currentColor" opacity=".2" stroke-width="2"/>
      <path fill="#fffaef" stroke-width="8" d="M119 21h23v5h5v6h5v16h17v5h6v6h5v15h10v6h6v6h6v6h5v24h-5v6h-10v7h-12v9h-16l-21-6h-29l-18 6H80v-9H68v-7H58v-6h-5V92h5v-6h6v-6h6v-6h10V59h5v-6h6v-5h17V32h5v-6h6z"/>
      <path d="M111 77v12m41-12v12" stroke-width="9"/>
      <g stroke-width="4">
        <path d="M130 119Q112 98 84 100l3 16 43 12 43-12 3-16q-28-2-46 19Z" fill="#fff"/>
        <path d="M130 119q-4-29 12-38-6 11-2 29l-10 9Z" fill="#fff6d9"/>
        <path d="M130 119q-19-12-52-8l5 32q24-3 43 4h8q19-7 43-4l5-32q-33-4-52 8Z" fill="#555358"/>
        <path d="M90 117q16 0 27 5m26 0q11-5 26-5" stroke="#838085" stroke-width="2.5"/>
        <path d="M125 118h10v30h-10z" fill="#ffdb64"/>
      </g>
      <g fill="#fffaef" stroke-width="5">
        <path id="paw" d="M72 122h10v4h5v10h-5v4H72v-4h-5v-10h5z"/>
        <use href="#paw" transform="translate(106 -6)"/>
      </g>
      <path fill="#ffdb64" stroke-width="4" d="M201 17h7v8h4v4h8v7h-8v4h-4v8h-7v-8h-4v-4h-8v-7h8v-4h4z"/>
      <path d="M61 37v15m-7-8h14m154 19v8m-4-4h8" stroke="#eeb439" stroke-width="4"/>
    </g>
  </svg>
  <h1>你好，我是 <i>π<svg viewBox="0 0 50 10" aria-hidden="true"><path fill="#ffda62" d="M1 6Q19 0 48 2L46 7Q23 5 3 10Z"/></svg></i></h1>
  <p>我是你的 AI 阅读伙伴。<br class="narrow">选中一段原文，和我聊聊。<br>读完一章，再一起整理书摘和笔记。</p>
</header>
<section aria-labelledby="connections">
  <h2 id="connections">
    <svg viewBox="0 0 20 24" aria-hidden="true"><path d="M3 2h14v20l-7-5-7 5Z" fill="#ffdc6b" stroke="#232125" stroke-width="2" stroke-linejoin="round"/></svg>
    连接与授权
  </h2>
  <details>
    <summary>为什么要连接其他应用？<svg viewBox="0 0 20 20" aria-hidden="true"><path stroke="currentColor" stroke-width="1.7" d="M2 10h16"/><path class="vertical" stroke="currentColor" stroke-width="1.7" d="M10 2v16"/></svg></summary>
    <p>在 π 里读书、记笔记，无需连接其他应用。想让 π 帮你查看 GitHub 仓库里的文件时，再连接对应的服务。</p>
  </details>
  <details>
    <summary>授权后，π 能访问哪些内容？<svg viewBox="0 0 20 20" aria-hidden="true"><path stroke="currentColor" stroke-width="1.7" d="M2 10h16"/><path class="vertical" stroke="currentColor" stroke-width="1.7" d="M10 2v16"/></svg></summary>
    <p>这取决于你连接的账号和授予的权限。请在服务方的授权页核对账号和权限范围。如果使用个人令牌，请只授予完成任务所需的权限。</p>
  </details>
  <details>
    <summary>如何断开连接？<svg viewBox="0 0 20 20" aria-hidden="true"><path stroke="currentColor" stroke-width="1.7" d="M2 10h16"/><path class="vertical" stroke="currentColor" stroke-width="1.7" d="M10 2v16"/></svg></summary>
    <p>在 π 的「插件与技能」中，进入「插件」下的「我的」，选择连接器并卸载。如果只从工具栏隐藏它，π 仍能调用它。你也可以在对应服务的账号设置中撤销授权或删除令牌。</p>
  </details>
</section>
</main>
</body>
</html>''';
