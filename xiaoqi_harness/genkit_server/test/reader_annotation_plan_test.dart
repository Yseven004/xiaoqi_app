import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/reader_annotation_plan.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/ui_extension_service.dart';

void main() {
  final anchor = 'a' * 64;
  test(
    'plans can only annotate the selected anchor with bounded plain text',
    () {
      final request = ReaderAnnotationRequest({
        'event': 'annotate',
        'anchor': anchor,
      });
      expect(request.accept({'anchor': anchor, 'note': ' A note '}), {
        'anchor': anchor,
        'note': 'A note',
      });
      for (final invalid in [
        {'anchor': 'b' * 64, 'note': 'Other paragraph'},
        {'anchor': anchor, 'note': ' '},
        {'anchor': anchor, 'note': 'x' * 2001},
        {'anchor': anchor, 'note': 'Text', 'url': 'https://example.com'},
      ]) {
        expect(() => request.accept(invalid), throwsFormatException);
      }
      expect(
        () => ReaderAnnotationRequest({'event': 'revise', 'anchor': anchor}),
        throwsFormatException,
      );
      final revise = ReaderAnnotationRequest({
        'event': 'revise',
        'anchor': anchor,
        'previous_note': 'Old',
        'feedback': 'Rephrase',
      });
      expect(revise.prompt('Original')['feedback'], 'Rephrase');
    },
  );

  test(
    'reading uses the granted current installation and its own skill bytes',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'reader-annotation-plan-test-',
      );
      final store = CloudStore(root: root.path);
      addTearDown(() async {
        store.close();
        await root.delete(recursive: true);
      });
      const skill =
          '---\nname: reader-example\ndescription: Explain reader selections\n---\nWrite one question.';
      final archive = Archive()
        ..add(
          ArchiveFile.string(
            '.claude-plugin/plugin.json',
            '{"name":"reader-example","description":"Reading tools"}',
          ),
        )
        ..add(ArchiveFile.string('skills/note/SKILL.md', skill))
        ..add(
          ArchiveFile.string(
            'xiaoqi-capability.json',
            jsonEncode({
              'id': 'reader-example',
              'type': 'plugin',
              'developer': 'Fixture',
              'version': '1.0.0',
              'host_api': 1,
              'ui': {
                'schema_version': 1,
                'permissions': ['reader.selection'],
                'extensions': [
                  {
                    'id': 'note',
                    'slot': 'reader.toolbar',
                    'renderer': 'native',
                    'component': 'reader.annotation.toolbar',
                    'component_version': 1,
                    'title': 'Annotate',
                    'action': 'reader.annotate',
                  },
                ],
              },
            }),
          ),
        );
      final importer = CapabilityImportService(store);
      final inspection = await importer.inspectUpload(
        'owner',
        'reader.zip',
        ZipEncoder().encode(archive),
      );
      final candidate = (inspection['candidates'] as List).singleWhere(
        (e) => e['kind'] == 'plugin',
      );
      final saved = await importer.install(
        'owner',
        inspection['id'],
        candidate['id'],
      );
      final id = saved.value['id'] as String,
          version = saved.value['current_version_id'] as String;
      final request = ReaderAnnotationRequest({
        'capability_id': id,
        'version_id': version,
        'extension_id': 'note',
        'event': 'annotate',
        'anchor': anchor,
      });
      final ui = UiExtensionService(store);
      expect(() => request.skill(store, 'owner'), throwsStateError);
      final granted = ui.setGrant('owner', id, version, true, saved.revision);
      expect(request.skill(store, 'owner'), skill);
      expect(() => request.skill(store, 'other'), throwsStateError);
      ui.setGrant('owner', id, version, false, granted.revision);
      expect(() => request.authorize(store, 'owner'), throwsStateError);
    },
  );
}
