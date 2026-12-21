import 'dart:convert';
import 'package:pi_resources/documents.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_documents.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';

void main() {
  test(
    'public catalog covers all anchors, exercises, figures and local assets',
    () async {
      expect(documents.map((d) => d.id).toSet(), hasLength(19));
      final index = await agentDocumentResponse('').readAsString();
      final practices = <String, String>{};
      for (final doc in documents) {
        expect(index, contains(doc.path()));
        final page = agentDocumentResponse(doc.id);
        expect(page.statusCode, 200);
        expect(
          page.headers['content-security-policy'],
          contains("default-src 'none'"),
        );
        final html = await page.readAsString();
        expect(html, contains('/docs/$edition.css?v=2'));
        expect(html, isNot(contains('/docs/OFL.txt')));
        expect(html, contains(doc.abstract));
        expect(html, contains(const HtmlEscape().convert(doc.sources)));
        expect(html, isNot(contains('Authorization')));
        expect(
          doc.sections.map((s) => s.id).toSet(),
          hasLength(doc.sections.length),
        );
        for (final s in doc.sections) {
          expect(html, contains('id="${s.id}"'));
          expect(html, contains('href="#${s.id}"'));
          if (s.cite case final cite?)
            expect(Uri.parse(cite.url).scheme, 'https');
          if (s.figure case final d?) {
            expect(d.lanes, hasLength(3));
            expect(html, contains(d.caption));
            for (final e in d.steps) {
              expect(d.lanes[e.$1], isNot(d.lanes[e.$2]));
            }
          }
          if (s.practice case final e?) {
            practices[doc.id] = e.template;
            expect(html, contains('复制模板'));
            expect(e.sample, isNotEmpty);
          }
        }
      }
      expect(practices, hasLength(4));
      final skill = utf8.encode(practices['skills']!);
      final single = CapabilityImportService.discover({'SKILL.md': skill}, '');
      expect(single.single['kind'], 'skill');
      final kit = CapabilityImportService.discover({
        'plugin.json': utf8.encode(practices['plugins']!),
        'skills/review-card/SKILL.md': skill,
      }, '');
      expect(kit.single['kind'], 'plugin');
      expect(jsonDecode(practices['plugins']!)['name'], 'review-kit');
      expect(jsonDecode(practices['tool-design']!)['inputSchema']['required'], [
        'note',
      ]);
      expect(practices['skills'], startsWith('---\nname: review-card\n'));
      expect(practices['mcp-tools']!.split('\n').map(jsonDecode).last['id'], 2);
      final css = await agentDocumentResponse('$edition.css').readAsString();
      expect(css, contains('system-ui,sans-serif'));
      expect(css, isNot(contains('@font-face')));
      expect(css, isNot(contains('PiDoc')));
      for (final id in ['PiDoc-Regular.otf', 'PiDoc-Bold.otf', 'OFL.txt']) {
        expect(agentDocumentResponse(id).statusCode, 404);
      }
      for (final id in ['$edition.js', '$edition.css']) {
        final r = agentDocumentResponse(id);
        expect(r.statusCode, 200);
        expect((await r.read().expand((b) => b).length), greaterThan(100));
      }
      expect(agentDocumentResponse('../').statusCode, 404);
    },
  );
}
