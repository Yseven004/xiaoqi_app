import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/web_service.dart';

void main() {
  test(
    'target permission and not-found statuses cannot trigger fallback',
    () async {
      for (final status in [401, 403, 404, 410]) {
        var calls = 0;
        final web = WebService(
          tinyFishKey: 'tiny',
          deepSeekKey: 'deep',
          resolveHost: (_) async => [InternetAddress('93.184.216.34')],
          client: MockClient((_) async {
            calls++;
            return http.Response(
              jsonEncode({
                'results': [],
                'errors': [
                  {'error': 'target_http_error', 'status': status},
                ],
              }),
              200,
            );
          }),
        );
        await expectLater(
          web.fetch('https://example.com'),
          throwsFormatException,
        );
        expect(calls, 1);
      }
    },
  );
  test(
    'malformed fetch response falls back rather than masquerading as an invalid URL',
    () async {
      var calls = 0;
      final web = WebService(
        tinyFishKey: 'tiny',
        deepSeekKey: 'deep',
        resolveHost: (_) async => [InternetAddress('93.184.216.34')],
        client: MockClient((request) async {
          calls++;
          return request.url.host.contains('tinyfish')
              ? http.Response('not json', 200)
              : http.Response(
                  '{"title":"page","content":"verified text"}',
                  200,
                );
        }),
      );
      final result = await web.fetch('https://example.com');
      expect(result['provider'], 'deepseek');
      expect(result['fallback_reason'], 'invalid_response');
      expect(calls, 2);
    },
  );
  WebService service(
    Future<http.Response> Function(http.Request) handler, {
    String key = 'tiny',
    void Function()? check,
  }) => WebService(
    tinyFishKey: key,
    deepSeekKey: 'deep',
    client: MockClient(handler),
    checkCancelled: check,
    resolveHost: (_) async => [InternetAddress('93.184.216.34')],
  );
  http.Response json(Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

  test('TinyFish search sends minimal query; empty is valid', () async {
    var calls = 0;
    final web = service((request) async {
      calls++;
      expect(request.method, 'GET');
      expect(request.url.host, 'api.search.tinyfish.ai');
      expect(request.url.queryParameters, {
        'query': 'dart site:dart.dev',
        'purpose': '文档',
      });
      expect(request.headers['X-API-Key'], 'tiny');
      return json({'results': []});
    });
    final result = await web.search('dart site:dart.dev', purpose: '文档');
    expect(result['sources'], isEmpty);
    expect(result['provider'], 'tinyfish');
    expect(calls, 1);
  });

  test('a later read preserves the search icon without fetching it', () async {
    const url = 'https://example.com/article';
    var calls = 0;
    final web = service((_) async {
      calls++;
      return json({
        'results': [
          {'url': url, 'title': '标题', 'favicon': '/assets/icon.png'},
        ],
      });
    });
    final result = await web.search('查询');
    final sources = WebService.mergeSources(
      (result['sources'] as List).cast<Map>(),
      [
        {'url': url, 'site_icon': '', 'title': '正文'},
        {'url': url, 'site_icon': 'https://127.0.0.1/bad', 'title': ''},
      ],
    );
    expect(sources.single['site_icon'], 'https://example.com/assets/icon.png');
    expect(sources.single['title'], '正文');
    expect(WebService.siteIcon(url, {'favicon': 'javascript:bad'}), isNull);
    expect(
      WebService.siteIcon(url, {'favicon': 'https://key@example.com/icon'}),
      isNull,
    );
    expect(calls, 1);
  });

  test('search limits sources and marks snippet evidence', () async {
    final web = service(
      (_) async => json({
        'results': List.generate(
          8,
          (i) => {
            'title': '标题$i',
            'url': 'https://example.com/$i',
            'snippet': '摘要$i',
          },
        ),
      }),
    );
    final result = await web.search('查询', limit: 2);
    expect(result['sources'], hasLength(2));
    expect(
      (result['sources'] as List).first['source_id'],
      'https://example.com/0',
    );
    expect(result['evidence_type'], 'search_snippet');
  });

  for (final status in [401, 402, 429, 500]) {
    test('HTTP $status falls back once', () async {
      final hosts = <String>[];
      final web = service((request) async {
        hosts.add(request.url.host);
        if (request.url.host.contains('tinyfish'))
          return http.Response('', status);
        return json({
          'results': [
            {'url': 'https://example.com', 'title': '备用', 'summary': '证据'},
          ],
        });
      });
      final result = await web.search('测试');
      expect(hosts, ['api.search.tinyfish.ai', 'api.deepseek.com']);
      expect(result['provider'], 'deepseek');
      expect(result['fallback_reason'], 'http_$status');
    });
  }

  test('missing key uses fallback directly', () async {
    final web = service((request) async {
      expect(request.url.host, 'api.deepseek.com');
      return json({
        'results': [
          {'url': 'https://example.com', 'title': '备用'},
        ],
      });
    }, key: '');
    expect((await web.search('测试'))['fallback_reason'], 'not_configured');
  });

  test('cancellation prevents fallback', () async {
    var cancelled = false, calls = 0;
    final web = service(
      (_) async {
        calls++;
        cancelled = true;
        return http.Response('', 500);
      },
      check: () {
        if (cancelled) throw StateError('cancelled');
      },
    );
    await expectLater(web.search('测试'), throwsStateError);
    expect(calls, 1);
  });

  test(
    'fetch requests Markdown and pages Unicode without refetching',
    () async {
      var calls = 0;
      final web = service((request) async {
        calls++;
        expect(jsonDecode(request.body)['format'], 'markdown');
        return json({
          'results': [
            {'url': 'https://example.com', 'title': '正文', 'text': '甲😀乙丙'},
          ],
        });
      });
      final doc = await web.fetch('https://example.com');
      final first = WebService.page(doc, maxChars: 2);
      expect(first['content'], '甲😀');
      expect(first['next_start_char'], 2);
      expect(WebService.page(doc, start: 2)['content'], '乙丙');
      expect(calls, 1);
      expect(doc['evidence_type'], 'page_content');
    },
  );

  test('learning links include source metadata and article text', () async {
    final web = service((request) async {
      expect(jsonDecode(request.body), containsPair('page_metadata', true));
      return json({
        'results': [
          {
            'url': 'https://example.com/article',
            'title': 'Fallback title',
            'page_metadata': {
              'og': {'title': 'Article title', 'site_name': 'Example'},
              'og:image': 'https://cdn.example.com/cover.jpg',
            },
            'text':
                '<main><nav>Navigation</nav><h2>Chapter</h2><p>Body</p></main>',
          },
        ],
      });
    });
    expect(await web.fetchLearningLink('https://example.com/article'), {
      'title': 'Article title',
      'site_name': 'Example',
      'cover_url': 'https://cdn.example.com/cover.jpg',
      'content_kind': 'article',
      'content': '## Chapter\n\nBody',
    });
  });

  test(
    'learning links select the article and preserve nested list text once',
    () async {
      final web = service((_) async {
        return json({
          'results': [
            {
              'url': 'https://example.com/article',
              'text': '''
              <main>
                <p>Unrelated introduction</p>
                <aside><article><p>Related story</p></article></aside>
                <article>
                  <h2>Chapter</h2>
                  <ul>
                    <li>Introduction <em>to the list</em>
                      <p>Nested paragraph</p>
                      <ul><li>Nested list item</li></ul>
                      Follow-up text
                    </li>
                    <li>Unwrapped list item</li>
                  </ul>
                </article>
                <p>Unrelated conclusion</p>
              </main>
            ''',
            },
          ],
        });
      });
      final result = await web.fetchLearningLink('https://example.com/article');
      expect(result['content_kind'], 'article');
      expect(
        result['content'],
        [
          '## Chapter',
          'Introduction to the list',
          'Nested paragraph',
          'Nested list item',
          'Follow-up text',
          'Unwrapped list item',
        ].join('\n\n'),
      );
    },
  );

  test('learning video includes public caption cues with timestamps', () async {
    const trackUrl = 'https://example.com/text/zh.vtt';
    var calls = 0;
    final web = service((request) async {
      calls++;
      final body = jsonDecode(request.body) as Map;
      if (calls == 1) {
        return json({
          'results': [
            {
              'url': 'https://example.com/video',
              'title': 'Video',
              'text':
                  '<video><track kind="chapters" src="chapter.vtt"><track '
                  'kind="captions" default src="/text/zh.vtt"></video>'
                  '<p>Video page chrome</p>',
            },
          ],
        });
      }
      expect(body['urls'], [trackUrl]);
      return json({
        'results': [
          {
            'url': trackUrl,
            'text':
                'WEBVTT\r\n\r\nNOTE ignored\r\n\r\n'
                'cue-1\r\n00:00:04.000 --> 00:00:07.000 align:start\r\n'
                '<i>Hello</i> &amp; welcome.\r\n',
          },
        ],
      });
    });
    final result = await web.fetchLearningLink('https://example.com/video');
    expect(result['content_kind'], 'captions');
    expect(result['content'], '[00:00:04.000] Hello & welcome.');
    expect(calls, 2);
  });

  test('video page chrome and private assets are not indexed', () async {
    var calls = 0;
    final web = service((_) async {
      calls++;
      return json({
        'results': [
          {
            'url': 'https://www.youtube.com/watch?v=abc',
            'title': 'Video',
            'page_metadata': {
              'og': {'image': 'https://127.0.0.1/cover.jpg'},
            },
            'text':
                '<p>Subscribe</p><video><track src="http://127.0.0.1/track.vtt"></video>',
          },
        ],
      });
    });
    final result = await web.fetchLearningLink(
      'https://www.youtube.com/watch?v=abc',
    );
    expect(result['content_kind'], 'link');
    expect(result, isNot(contains('content')));
    expect(result, isNot(contains('cover_url')));
    expect(calls, 1);
  });

  test('a caption redirected to a private URL is not read', () async {
    var calls = 0;
    final web = service((_) async {
      calls++;
      return json({
        'results': [
          if (calls == 1)
            {
              'url': 'https://example.com/video',
              'text': '<video><track src="/subtitles.vtt"></video>',
            }
          else
            {
              'url': 'https://example.com/subtitles.vtt',
              'final_url': 'http://127.0.0.1/subtitles.vtt',
              'text': 'WEBVTT\n\n00:00:00.000 --> 00:00:05.000\nDo not index',
            },
        ],
      });
    });
    final result = await web.fetchLearningLink('https://example.com/video');
    expect(result['content_kind'], 'link');
    expect(result, isNot(contains('content')));
    expect(calls, 2);
  });

  for (final error in [
    'login_required',
    'page_not_found',
    'invalid_redirect_url',
  ]) {
    test('$error never falls back', () async {
      var calls = 0;
      final web = service((_) async {
        calls++;
        return json({
          'results': [],
          'errors': [
            {'error': error},
          ],
        });
      });
      await expectLater(
        web.fetch('https://example.com'),
        throwsFormatException,
      );
      expect(calls, 1);
    });
  }

  test('dangerous URLs are rejected before a request', () async {
    final web = service((_) async => throw StateError('must not request'));
    for (final url in [
      'file:///etc/passwd',
      'http://localhost',
      'http://127.0.0.1',
      'http://169.254.169.254/latest',
      'http://10.0.0.1',
      'https://u:p@example.com',
      'http://[::1]',
      'http://[::ffff:127.0.0.1]',
      'https://example.com:8080',
    ]) {
      await expectLater(web.fetch(url), throwsFormatException, reason: url);
    }
  });

  test('private DNS resolution is rejected', () async {
    final web = WebService(
      tinyFishKey: 'tiny',
      deepSeekKey: '',
      resolveHost: (_) async => [InternetAddress('192.168.1.2')],
    );
    addTearDown(web.close);
    await expectLater(
      web.fetch('https://private.example.com'),
      throwsFormatException,
    );
  });

  test('both providers failing remains a failure', () async {
    var calls = 0;
    final web = service((_) async {
      calls++;
      return http.Response('', 500);
    });
    await expectLater(web.search('查询'), throwsException);
    expect(calls, 2);
  });
}
