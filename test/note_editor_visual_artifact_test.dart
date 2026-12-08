import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/services/note_editor_visual_artifact.dart';

void main() {
  final data = {
    'schemaVersion': 1,
    'title': '采购流程',
    'summary': '从询价到交付',
    'previewSvg':
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'viewBox="0 0 100 50"><text x="1" y="20">询价 → 交付</text></svg>',
  };

  NoteVisualArtifact parse([Map<String, Object> extra = const {}]) =>
      NoteVisualArtifact.parse(utf8.encode(jsonEncode({...data, ...extra})));

  test(
    'a static-only graphic retains its preview and has no interactive view',
    () {
      final visual = parse();
      expect(visual.previewSvg, data['previewSvg']);
      expect(visual.aspectRatio, 2);
      expect(visual.hasInteraction, isFalse);
      expect(() => visual.sandboxDocument, throwsStateError);
    },
  );

  test(
    'existing interactive visualizations keep their sandbox and preview',
    () {
      final visual = parse({'interactiveHtml': '<button>计算</button>'});
      expect(visual.hasInteraction, isTrue);
      expect(visual.sandboxDocument, contains('sandbox="allow-scripts"'));
      expect(visual.sandboxDocument, contains('计算'));
      expect(visual.previewSvg, data['previewSvg']);
      expect(() => parse({'interactiveHtml': true}), throwsFormatException);
      expect(
        () => parse({
          'previewSvg': '<svg viewBox="0 0 100 50"><script>1</script></svg>',
        }),
        throwsFormatException,
      );
    },
  );
}
