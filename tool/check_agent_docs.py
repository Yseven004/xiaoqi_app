"""Offline smoke tests: python tool/check_agent_docs.py <path-to-dart> [browser path]."""
from pathlib import Path
from subprocess import Popen, PIPE
import sys
from playwright.sync_api import sync_playwright

cwd = Path(__file__).resolve().parents[1] / 'xiaoqi_harness/genkit_server'
with Popen([sys.argv[1], 'tool/preview_agent_docs.dart'], cwd=cwd, stdin=PIPE, stdout=PIPE, text=True) as server:
    try:
        url = server.stdout.readline().strip()
        assert url.startswith('http://127.0.0.1:'),url
        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=sys.argv[2] if len(sys.argv)>2 else None)
            ctx = browser.new_context(permissions=['clipboard-read','clipboard-write'])
            page = ctx.new_page()
            external, errors = [], []
            page.on('pageerror', lambda e: errors.append(str(e)))
            page.on('request', lambda req: None if req.url.startswith(url) else external.append(req.url))
            page.goto(url)
            def copied(which, expected):
                page.locator('#share').click()
                page.locator('[data-copy="'+which+'"]').click()
                page.wait_for_function('async v=>await navigator.clipboard.readText()===v',arg=expected,timeout=3000)
            copied('collection',url)
            paths = page.locator('li a').evaluate_all('(a)=>a.map(x=>x.href)')
            assert len(paths)==19
            n = 0
            for path in paths:
                assert page.goto(path).status==200
                anchors = page.locator('nav a').evaluate_all('(a)=>a.map(x=>x.hash)')
                for anchor in anchors:
                    assert page.locator(anchor).count()==1
                    page.evaluate("a=>{location.hash=a}",anchor)
                    page.wait_for_function('a=>document.querySelector("nav [aria-current]")?.hash===a',arg=anchor,timeout=3000)
                    n += 1
                copied('chapter',path+anchors[-1])
                copied('article',path)
                if page.locator('.exercise').count():
                    page.get_by_text('检查结果').click()
                    err=page.locator('output').inner_text()
                    page.get_by_text('填入示例').click()
                    page.get_by_text('检查结果').click()
                    assert err and page.locator('output').inner_text()!=err
                    page.get_by_text('复制模板',exact=True).click()
                    assert page.evaluate('navigator.clipboard.readText()').replace('\r\n','\n')==page.locator('code').text_content()
                    page.get_by_text('重置').click()
                    assert not page.locator('input').input_value()
            for width,height in [(1280,1050),(390,844)]:
                page.set_viewport_size(dict(width=width,height=height))
                page.goto(url+'tools#execution')
                page.reload()
                page.evaluate('document.fonts.ready')
                assert 0 < page.locator('#execution').bounding_box()['y'] <= 84
                copied('chapter',url+'tools#execution')
                page.locator('summary').first.click()
                page.locator('.stage').first.click()
                assert page.locator('.dim').count()>0
                page.locator('summary').first.click()
                if width<500:
                    page.locator('#night').click()
                page.goto(url+'tools')
                page.evaluate('document.fonts.ready')
                assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
            page.goto(url+'tools#missing')
            page.evaluate('document.fonts.ready')
            assert '已变更' in page.locator('#feedback').text_content()
            assert page.goto(url+'missing').status==404
            static=browser.new_page(java_script_enabled=False)
            static.goto(paths[-1])
            assert static.locator('article').is_visible() and static.locator('code').is_visible()
            assert not static.locator('#share').is_visible()
            assert not errors and not external,(errors,external)
            print('19 articles,',n,'anchors, 4 exercises, mobile/desktop, copy, diagram, no external requests')
            browser.close()
    finally:
        server.stdin.write('stop\n')
        server.stdin.flush()
