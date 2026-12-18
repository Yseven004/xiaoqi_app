import 'package:flutter/foundation.dart';
import 'account_preferences.dart';
import 'account_storage.dart';

const deepSeekChatModelId = 'deepseek-flash';

enum HomeChatReasoningLevel { low, high, max }

extension HomeChatReasoningLevelLabel on HomeChatReasoningLevel {
  String get label => switch (this) {
    HomeChatReasoningLevel.low => '低',
    HomeChatReasoningLevel.high => '高',
    HomeChatReasoningLevel.max => '最高',
  };

  static HomeChatReasoningLevel? parse(String? value) => switch (value) {
    'low' => HomeChatReasoningLevel.low,
    'high' => HomeChatReasoningLevel.high,
    'max' => HomeChatReasoningLevel.max,
    _ => null,
  };
}

class HomeChatModelSelection {
  const HomeChatModelSelection({required this.reasoningLevel});

  static const initial = HomeChatModelSelection(
    reasoningLevel: HomeChatReasoningLevel.high,
  );

  final HomeChatReasoningLevel reasoningLevel;
  String get modelId => deepSeekChatModelId;

  HomeChatModelSelection withReasoning(HomeChatReasoningLevel next) =>
      HomeChatModelSelection(reasoningLevel: next);
}

class HomeChatModelPreferences {
  HomeChatModelPreferences._();

  static HomeChatModelPreferences get instance =>
      AccountStorage.current.resource(HomeChatModelPreferences._);
  final _owner = AccountStorage.current;
  static const _reasoningKey = 'home_chat.default_reasoning.v1';

  final ValueNotifier<HomeChatModelSelection> defaultSelection = ValueNotifier(
    HomeChatModelSelection.initial,
  );
  Future<void>? _loading;
  bool _loaded = false;

  Future<void> load() {
    _owner.checkActive();
    if (_loaded) return Future<void>.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final preferences = await SharedPreferences.getInstance();
    final level = HomeChatReasoningLevelLabel.parse(
      preferences.getString(_reasoningKey),
    );
    defaultSelection.value = HomeChatModelSelection(
      reasoningLevel: level ?? HomeChatReasoningLevel.high,
    );
    _loaded = true;
  }

  Future<void> saveDefault(HomeChatModelSelection selection) async {
    await load();
    _owner.checkActive();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_reasoningKey, selection.reasoningLevel.name);
    defaultSelection.value = selection;
  }
}
