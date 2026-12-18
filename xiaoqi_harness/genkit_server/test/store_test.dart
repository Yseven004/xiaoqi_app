import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:genkit/experimental.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

void main() {
  late Directory directory;

  setUp(
    () => directory = Directory.systemTemp.createTempSync('xiaoqi-store-test-'),
  );
  tearDown(() => directory.deleteSync(recursive: true));

  test(
    'opens existing single-server SQLite schema and preserves CAS revisions',
    () {
      final legacy = sqlite3.open(p.join(directory.path, 'xiaoqi.sqlite3'));
      legacy.execute(
        'CREATE TABLE documents (key TEXT PRIMARY KEY, document TEXT NOT NULL, revision INTEGER NOT NULL)',
      );
      legacy.execute(
        'CREATE TABLE objects (key TEXT PRIMARY KEY, updated_at INTEGER NOT NULL)',
      );
      legacy.execute('INSERT INTO documents VALUES (?, ?, ?)', [
        'draft/personal/one',
        jsonEncode({'id': 'one'}),
        7,
      ]);
      legacy.close();

      final store = CloudStore(root: directory.path);
      expect(store.get('draft/personal/one')?.revision, 7);
      expect(store.get('draft/personal/one')?.value['id'], 'one');
      final updated = store.put('draft/personal/one', {
        'id': 'one',
        'text': 'new',
      }, 7);
      expect(updated.revision, 8);
      expect(
        () => store.put('draft/personal/one', {'id': 'one'}, 7),
        throwsA(isA<RevisionConflict>()),
      );
      store.close();
    },
  );

  test('stores immutable skill ZIPs and private task blobs', () {
    final store = CloudStore(root: directory.path);
    store.putImmutable('tenants/personal/capabilities/demo/v1.zip', {
      'SKILL.md': utf8.encode(
        '---\nname: demo\ndescription: test\n---\n# Demo',
      ),
      'scripts/run.py': utf8.encode('print("ok")'),
    });
    expect(
      utf8.decode(
        store.getImmutable(
          'tenants/personal/capabilities/demo/v1.zip',
        )['SKILL.md']!,
      ),
      contains('# Demo'),
    );
    store.putTaskBlob('tenants/personal/tasks/t1/artifacts/a1', [1, 2, 3]);
    expect(store.getObject('tenants/personal/tasks/t1/artifacts/a1'), [
      1,
      2,
      3,
    ]);
    expect(store.summary(), {'documents': 0, 'objects': 2, 'object_files': 2});
    store.close();
  });

  test(
    'session head follows update time when sibling creation dates match',
    () async {
      final store = CloudStore(root: directory.path);
      addTearDown(store.close);
      final sessions = CloudSessionStore(store);
      const scope = {'tenant_id': 'owner'};
      for (final id in ['root', 'z-earlier', 'a-later']) {
        await sessions.saveSnapshot(
          id,
          (_) => SessionSnapshot(
            snapshotId: id,
            sessionId: 'siblings',
            parentId: id == 'root' ? null : 'root',
            createdAt: '2026-12-01T00:00:00Z',
            updatedAt: id == 'a-later'
                ? '2026-12-01T00:03:00Z'
                : '2026-12-01T00:01:00Z',
            state: SessionState(sessionId: 'siblings', messages: const []),
          ),
          context: scope,
        );
      }
      expect(
        (await sessions.getSnapshot(
          sessionId: 'siblings',
          context: scope,
        ))?.snapshotId,
        'a-later',
      );
      expect(
        (await sessions.getSnapshot(
          snapshotId: 'z-earlier',
          context: scope,
        ))?.snapshotId,
        'z-earlier',
      );
    },
  );

  test('persists Genkit snapshots under an authenticated tenant', () async {
    final store = CloudStore(root: directory.path);
    final sessions = CloudSessionStore(store);
    final owner = {'tenant_id': 'owner'};
    final other = {'tenant_id': 'other'};

    Future<void> save(
      String tenant,
      String sessionId,
      String snapshotId, {
      String? parentId,
      String createdAt = '2026-10-10T00:00:00Z',
    }) async {
      await sessions.saveSnapshot(
        snapshotId,
        (_) => SessionSnapshot(
          snapshotId: snapshotId,
          sessionId: sessionId,
          parentId: parentId,
          createdAt: createdAt,
          state: SessionState(sessionId: sessionId, messages: const []),
        ),
        context: {'tenant_id': tenant},
      );
    }

    await save('owner', 'session-one', 'shared-snapshot');
    await save(
      'owner',
      'session-one',
      'snapshot-child',
      parentId: 'shared-snapshot',
      createdAt: '2026-10-10T00:01:00Z',
    );
    await save('other', 'session-two', 'shared-snapshot');

    expect(
      (await sessions.getSnapshot(
        snapshotId: 'shared-snapshot',
        context: owner,
      ))?.sessionId,
      'session-one',
    );
    expect(
      (await sessions.getSnapshot(
        snapshotId: 'shared-snapshot',
        context: other,
      ))?.sessionId,
      'session-two',
    );
    expect(
      await sessions.getSnapshot(snapshotId: 'snapshot-child', context: other),
      isNull,
    );
    expect(
      (await sessions.getSnapshot(
        sessionId: 'session-one',
        context: owner,
      ))?.snapshotId,
      'snapshot-child',
    );
    expect(
      await sessions.getSnapshot(sessionId: 'session-one', context: other),
      isNull,
    );
    store.close();
  });
}
