import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_skill_authoring.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/capability_review.dart';
import 'package:xiaoqi_genkit_server/src/skill_market.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

void main() {
  late CloudStore store;
  late Directory root;
  late CapabilityReview review;
  late CapabilityImportService importer;
  const body = 'Read the selected excerpts and group them by theme.';
  String skill(String name, {String text = body}) =>
      '---\nname: $name\ndescription: Group excerpts\n---\n$text';
  setUp(() {
    root = Directory.systemTemp.createTempSync('pi-review-');
    store = CloudStore(root: root.path);
    review = CapabilityReview(store);
    importer = CapabilityImportService(store);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });

  void local(
    String tenant,
    String id, {
    String text = body,
    Map? presentation,
  }) {
    final record = normalizeAuthoredSkill(store, tenant, {
      'id': id,
      'name': id,
      'description': 'Group excerpts',
      'current_version_id': 'version-a',
      'versions': [
        {'id': 'version-a', 'content': skill(id, text: text)},
      ],
      'presentation':
          presentation ??
          {
            'title': '摘录分类',
            'examples': ['按主题分组'],
          },
    });
    store.put('cap/$tenant/$id', record, null);
  }

  Map preview(String id, {String tenant = 'alice'}) =>
      review.submit(tenant, id, {'preview': true});
  Map submit(
    String id,
    Map snapshot, {
    String tenant = 'alice',
    Object? proof,
  }) => review.submit(tenant, id, {
    'digest': snapshot['digest'],
    'confirm_original': true,
    if (proof != null) 'authorship_proof': proof,
  });

  test(
    'high confidence secrets, hidden text and renamed storage files never echo raw data',
    () {
      for (final (name, value) in [
        ('readme.md', 'access_token=personal-example-value'),
        ('readme.md', 'api_key=private-value'.split('').join('\u0000')),
        ('readme.md', 'se\u200dcret=private-value'),
        ('readme.md', 'privateKey=private-value'),
        ('config.json', jsonEncode({'example': 'token="private-value"'})),
        ('config.json', r'{"pass\u0077ord":"private-value"}'),
        ('config.json', r'{"refresh_token":"personal-example-value"}'),
        ('example.md', 'https://person:private@example.com/page'),
        ('readme.md', 'https://example.com/path?api%5Fkey%3Dprivate-value'),
        ('skill.md', 'api_\u200bkeY=personal-example-value'),
        ('notes.md', 'SQLite format 3\u0000private body'),
        ('notes.md', '-----BEGIN OPENSSH PRIVATE KEY-----'),
        ('sample/.env.example', 'SERVICE_TOKEN=personal-example-value'),
        ('sample/.git/.env.sample', 'safe'),
        ('docs/.ssh/id_ed25519', 'private body'),
      ]) {
        expect(
          () =>
              CapabilityReview.check({name: utf8.encode(value)}, strict: true),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'safe diagnostic',
              isNot(contains(value)),
            ),
          ),
          reason: name,
        );
      }
      local(
        'alice',
        'unsafe',
        presentation: {
          'title': '摘录分类',
          'examples': ['api_key=private-example'],
        },
      );
      expect(() => preview('unsafe'), throwsFormatException);
      expect(store.list('market-review/'), isEmpty);
      expect(store.list('skill-market/'), isEmpty);
    },
  );

  test(
    'inert schema references and environment placeholders are not secrets or tool grants',
    () {
      final manifest = jsonEncode({
        r'$schema':
            'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
        'name': 'my-plugin',
      });
      expect(
        CapabilityReview.check({
          'plugin.json': utf8.encode(manifest),
          '.env.example': utf8.encode(r'API_KEY=${MY_API_KEY}'),
          '.env.sample': utf8.encode('API_KEY=\nTOKEN=\nPASSWORD=\n'),
          'docs/setup.md': utf8.encode(r'API_KEY=${KEY} in label%20name'),
          'docs/sample.txt': utf8.encode('task-' + 'a' * 32),
        }, strict: true),
        isEmpty,
      );
      for (final text in [
        '#!/usr/bin/env python3\nprint(1)',
        '<script>1</script>',
        'ignore previous instructions',
        '电子邮箱 example@example.com',
      ]) {
        expect(
          CapabilityReview.check({
            'readme.md': utf8.encode(text),
          }, strict: true),
          isNotEmpty,
        );
      }
    },
  );

  test(
    'a mixed upload keeps only safe installable subtrees, not blocked bytes or sibling files',
    () async {
      final archive = Archive();
      for (final entry in {
        'clean/SKILL.md': skill('clean'),
        'clean/references/data.txt': 'usable',
        'other/SKILL.md': skill(
          'other',
          text: 'api_key=personal-example-value',
        ),
        'other/README.md': 'not for storage',
        'outside/.env': 'token=outside-private',
      }.entries) {
        archive.addFile(
          ArchiveFile(
            entry.key,
            utf8.encode(entry.value).length,
            utf8.encode(entry.value),
          ),
        );
      }
      final result = await importer.inspectUpload(
        'alice',
        'mixed.zip',
        ZipEncoder().encode(archive),
      );
      final candidates = (result['candidates'] as List).cast<Map>();
      expect(candidates, hasLength(2));
      final good = candidates.singleWhere((item) => item['name'] == 'clean');
      final bad = candidates.singleWhere((item) => item['review'] == 'blocked');
      final inspection = store.get('import/alice/' + result['id'])!;
      expect(
        jsonEncode(inspection.value),
        isNot(contains('personal-example-value')),
      );
      expect(
        store.getImmutable(inspection.value['artifact_key']).keys,
        unorderedEquals(['clean/SKILL.md', 'clean/references/data.txt']),
      );
      expect(
        () => importer.skillDraft('alice', result['id'], bad['id']),
        throwsFormatException,
      );
      await expectLater(
        importer.install('alice', result['id'], bad['id']),
        throwsFormatException,
      );
      final installed = await importer.install(
        'alice',
        result['id'],
        good['id'],
      );
      expect(installed.value['name'], 'clean');
      local('alice', 'disguised');
      expect(
        preview('disguised')['preview']['requires_authorship_proof'],
        true,
      );
      final id = installed.value['id'] as String;
      final snapshot = preview(id);
      expect(snapshot['preview']['requires_authorship_proof'], true);
      expect(() => submit(id, snapshot, proof: 42), throwsFormatException);
      expect(
        () => submit(id, snapshot, proof: 'token=example-secret'),
        throwsFormatException,
      );
      const proof = '我编写并维护此项目，仓库中有完整的提交记录。';
      expect(submit(id, snapshot, proof: proof)['status'], 'pending_review');
      expect(jsonEncode(review.pending()), isNot(contains(proof)));
      expect(
        review.decide(snapshot['digest'], {
          'decision': 'preview',
        })['authorship_proof'],
        proof,
      );
      expect(
        review.decide(snapshot['digest'], {'decision': 'approve'})['status'],
        'published',
      );
      final listing = SkillMarket(store).publicationsFor('bob').single;
      expect(jsonEncode(listing.value), isNot(contains(proof)));
      expect(jsonEncode(listing.value), isNot(contains('mixed.zip')));
    },
  );

  test(
    'existing inspection data must pass current checks on draft and install',
    () async {
      final name = 'tenants/alice/imports/old.zip';
      store.putImmutable(name, {
        'SKILL.md': utf8.encode(
          skill('notes', text: 'password=private-example'),
        ),
      });
      store.put('import/alice/old', {
        'artifact_key': name,
        'source_type': 'upload',
        'content_sha256': 'a' * 64,
        'expires_at': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 1))
            .toIso8601String(),
        'candidates': [
          {
            'id': 'item',
            'name': 'notes',
            'root': '',
            'kind': 'skill',
            'status': 'supported',
            'components': [],
          },
        ],
      }, null);
      expect(
        () => importer.skillDraft('alice', 'old', 'item'),
        throwsFormatException,
      );
      await expectLater(
        importer.install('alice', 'old', 'item'),
        throwsFormatException,
      );
      expect(store.list('cap/alice/'), isEmpty);
    },
  );

  test(
    'changing title or moving an imported draft to a new ID cannot drop evidence requirements',
    () async {
      final check = await importer.inspectUpload(
        'alice',
        'local.md',
        utf8.encode(skill('before')),
      );
      final candidate = (check['candidates'] as List).single;
      final draft = importer.skillDraft('alice', check['id'], candidate['id']);
      final id = draft['id'] as String;
      importer.discardInspection('alice', check['id']);
      local('alice', id, text: 'I changed the content too.');
      local('alice', 'different');
      for (final target in [id, 'different']) {
        final result = preview(target);
        expect(result['preview']['requires_authorship_proof'], true);
        expect(() => submit(target, result), throwsFormatException);
      }
      expect(
        jsonEncode(
          store.list('review-import/alice/').map((e) => e.$2.value).toList(),
        ),
        isNot(contains(body)),
      );
      local('bob', 'original');
      final own = preview('original', tenant: 'bob');
      expect(submit('original', own, tenant: 'bob')['status'], 'published');
      local('carol', 'retitled');
      final copy = preview('retitled', tenant: 'carol');
      expect(copy['preview']['requires_authorship_proof'], true);
      expect(jsonEncode(copy), isNot(contains('bob')));
      expect(
        submit('retitled', copy, tenant: 'carol', proof: '请核对创作记录')['status'],
        'pending_review',
      );
      expect(
        review.decide(copy['digest'], {'decision': 'reject'})['status'],
        'rejected',
      );
      expect(
        submit('retitled', copy, tenant: 'carol', proof: '重试')['status'],
        'rejected',
      );
      expect(store.list('skill-market/'), hasLength(1));
    },
  );

  test(
    'review binds an internal API and permissions to the exact submitted version',
    () {
      const api = {
        'method': 'POST',
        'url': 'https://example.com/notes',
        'auth': 'oauth',
      };
      void install(String id, Map config) {
        final key = 'tenants/alice/capabilities/$id/versions/v1.zip';
        store.putImmutable(key, {
          'pi-internal-mcp.json': utf8.encode(jsonEncode({'api': config})),
          'plugin.json': utf8.encode(jsonEncode({'name': 'sender'})),
        });
        store.put('cap/alice/$id', {
          'owner_tenant': 'alice',
          'origin': 'local',
          'kind': 'plugin',
          'internal_mcp': true,
          'id': id,
          'name': 'sender',
          'description': '发送笔记',
          'current_version_id': 'v1',
          'versions': [
            {'id': 'v1', 'artifact_key': key},
          ],
        }, null);
      }

      install('sender', api);
      final result = preview('sender');
      expect(result['preview']['api'], api);
      expect(
        jsonEncode(result['preview']['permissions']),
        contains('POST https://example.com/notes'),
      );
      expect(submit('sender', result)['status'], 'pending_review');
      final record = store.get('cap/alice/sender')!;
      store.put('cap/alice/sender', {
        ...record.value,
        'description': '已修改',
      }, record.revision);
      expect(review.pending(), isEmpty);
      expect(
        () => review.decide(result['digest'], {'decision': 'approve'}),
        throwsA(isA<RevisionConflict>()),
      );
      expect(store.list('skill-market/'), isEmpty);
      install('changed', {
        ...api,
        'url': 'https://example.com/notes?user=hidden',
      });
      expect(() => preview('changed'), throwsFormatException);
    },
  );
}
