/// One-way, turn-local projection for prose only. Never resolves a tool call.
class CapabilityDisplayNames {
  const CapabilityDisplayNames.empty() : _labels = const {};

  CapabilityDisplayNames(Iterable<(String, String)> bindings) : _labels = {} {
    for (final (id, name) in bindings) {
      if (id.length > 128 || !_machineName.hasMatch(id)) continue;
      // Never substitute arbitrary Markdown from an installed package.
      final label = _plain.hasMatch(name) ? name : null;
      if (_labels.containsKey(id) && _labels[id] != label) {
        _labels[id] = null; // Ambiguous names cannot identify either package.
      } else {
        _labels[id] = label;
      }
    }
  }

  static final _machineName = RegExp(r'^[A-Za-z0-9]+[-_][A-Za-z0-9_-]+$');
  static final _plain = RegExp(r'^[\p{L}\p{N} ·._-]{1,80}$', unicode: true);
  final Map<String, String?> _labels;

  CapabilityNameBuffer buffer() => CapabilityNameBuffer._(_labels);

  String render(String text) {
    final stream = buffer();
    return stream.add(text) + stream.finish();
  }
}

/// Keep at most one unfinished identifier across provider chunks. Paths, URLs,
/// longer identifiers and fenced code are not prose references to a capability.
class CapabilityNameBuffer {
  CapabilityNameBuffer._(this._labels);

  final Map<String, String?> _labels;
  static final _runs = RegExp(r'[A-Za-z0-9_./:@%#?&=+\\-]+|`+|~+');
  String _pending = '';
  String? _fence;
  bool _longRun = false;

  String add(String value) => _read(value, end: false);
  String finish() => _read('', end: true);

  String _read(String value, {required bool end}) {
    if (_labels.isEmpty) return value;
    final text = _pending + value;
    _pending = '';
    final out = StringBuffer();
    var start = 0;
    for (final match in _runs.allMatches(text)) {
      final token = match[0]!;
      final continuing = _longRun && match.start == 0;
      _longRun = false;
      out.write(text.substring(start, match.start));
      final ticks = token.startsWith('`') || token.startsWith('~');
      if (!end &&
          match.end == text.length &&
          (ticks ? token.length < 3 : _fence == null)) {
        if (!continuing && token.length <= 129) {
          _pending = token;
          return out.toString();
        }
        _longRun = true;
      }
      if (ticks && token.length >= 3) {
        if (_fence == null) {
          _fence = token[0];
        } else if (_fence == token[0]) {
          _fence = null;
        }
      }
      final period = token.endsWith('.');
      final key = period ? token.substring(0, token.length - 1) : token;
      final label = _fence == null && !continuing ? _labels[key] : null;
      out.write(label == null ? token : '$label${period ? "." : ""}');
      start = match.end;
    }
    if (start < text.length) _longRun = false;
    out.write(text.substring(start));
    return out.toString();
  }
}
