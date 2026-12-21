import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart' as native;
import 'account_preferences.dart';
import 'account_storage.dart';

class ReadingCompanionPreferences {
  ReadingCompanionPreferences._();

  static ReadingCompanionPreferences get instance =>
      AccountStorage.current.resource(ReadingCompanionPreferences._);
  final _owner = AccountStorage.current;
  static const _key = 'reading-companion.enabled';

  final _enabled = ValueNotifier<bool>(true);
  Future<void>? _loading;
  bool _loaded = false;

  ValueListenable<bool> get enabled => _enabled;

  Future<void> load() async {
    _owner.checkActive();
    if (_loaded) return;
    await (_loading ??= _load());
  }

  Future<void> _load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final enabled = preferences.getBool(_key) ?? true;
      _loaded = true;
      _enabled.value = enabled;
    } catch (_) {
      // A later call can retry loading the preference.
    } finally {
      _loading = null;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    await load();
    _owner.checkActive();
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_key, enabled)) {
      throw StateError('伴读设置保存失败');
    }
    _enabled.value = enabled;
  }
}

/// One set of per-account keys and bounds for the reading screen and π.
/// The shared switch changes the next visible reading session only.
/// Pages are sent by the foreground reader, never from an app action.
class ReaderTranslation {
  const ReaderTranslation(this.bookId, this.sourceId);
  final int bookId, sourceId;
  static const _consent = 'reading-companion.translation-consent';
  static const disclosure = 'π 会将当前 PDF 页或电子书屏内正文发送给 DeepSeek。翻页后继续翻译，点击「原」可停止。';
  String get _key => 'reading-companion.translation.$bookId.$sourceId';

  bool allowed(native.SharedPreferences prefs) => prefs.getBool(_consent) ?? false;
  bool enabled(native.SharedPreferences prefs) =>
      allowed(prefs) && (prefs.getBool(_key) ?? false);
  Future<void> save(native.SharedPreferences prefs, bool next, {required bool consent}) async {
    if (next && !allowed(prefs)) {
      if (!consent) throw StateError('尚未确认连续翻译');
      if (!await prefs.setBool(_consent, true)) throw StateError('未能保存翻译设置');
    }
    if (!await prefs.setBool(_key, next)) throw StateError('未能保存翻译设置');
  }
}

class ReaderDisplay {
  static const _brightnessPreference = 'reading-companion.brightness';
  static bool get supportsBrightness =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  static const brightnessRange = (.05, 1.0);
  static const font = 1.0, margin = .04, line = 1.0;
  static const fontRange = (.8, 1.5), marginRange = (.025, .12), lineRange = (.85, 1.35);
  static Map<String, dynamic> read(native.SharedPreferences prefs) {
    final legacy = prefs.getString('reading-companion.turn');
    final ebook = prefs.getString('reading-companion.ebook-turn') ?? legacy;
    return {
      'font': prefs.getDouble('reading-companion.font') ?? font,
      'margin': prefs.getDouble('reading-companion.margin') ?? margin,
      'line': prefs.getDouble('reading-companion.line') ?? line,
      'dark': prefs.getBool('reading-companion.dark') ?? false,
      if (supportsBrightness) 'brightness': prefs.getDouble(_brightnessPreference) ?? 'system',
      'pdfTurn': (prefs.getString('reading-companion.pdf-turn') ?? legacy) == 'horizontal'
          ? 'horizontal'
          : 'vertical',
      'ebookTurn': const {'paper', 'horizontal'}.contains(ebook) ? ebook : 'vertical',
    };
  }

  static void validate(Map<String, dynamic> data) {
    const ranges = {'font': fontRange, 'margin': marginRange, 'line': lineRange};
    if (data.isEmpty) throw const FormatException('需要指定要更改的阅读设置');
    for (final MapEntry(:key, :value) in data.entries) {
      final range = ranges[key];
      if (range != null &&
          value is num &&
          value.isFinite &&
          value >= range.$1 &&
          value <= range.$2) {
        continue;
      }
      if (key == 'dark' && value is bool) continue;
      if (key == 'brightness' &&
          supportsBrightness &&
          (value == 'system' ||
              value is num &&
                  value.isFinite &&
                  value >= brightnessRange.$1 &&
                  value <= brightnessRange.$2)) {
        continue;
      }
      if (key == 'ebookTurn' && value == 'paper') continue;
      if ((key == 'ebookTurn' || key == 'pdfTurn') &&
          const {'horizontal', 'vertical'}.contains(value)) {
        continue;
      }
      throw const FormatException('请使用阅读页可选的范围');
    }
  }

  static Future<void> save(native.SharedPreferences prefs, Map<String, dynamic> data) async {
    validate(data);
    final writes = await Future.wait([
      for (final MapEntry(:key, :value) in data.entries)
        switch (key) {
          'brightness' when value == 'system' => prefs.remove(_brightnessPreference),
          'dark' => prefs.setBool('reading-companion.dark', value),
          'pdfTurn' => prefs.setString('reading-companion.pdf-turn', value),
          'ebookTurn' => prefs.setString('reading-companion.ebook-turn', value),
          _ => prefs.setDouble('reading-companion.$key', (value as num).toDouble()),
        },
    ]);
    if (writes.contains(false)) throw StateError('部分阅读设置保存失败，请核对');
  }
}
