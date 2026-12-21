part of 'app_action_service.dart';

extension _PreferenceActions on _Operation {
  Future<_Prepared> preferences() async {
    switch (action) {
      case AppAction.settings:
      case AppAction.modelLevel:
        final settings = HomeChatModelPreferences.instance;
        await settings.load();
        if (action == AppAction.settings) {
          return _Prepared.read({
            'level': settings.defaultSelection.value.reasoningLevel.name,
            'levels': {for (final l in HomeChatReasoningLevel.values) l.name: l.label},
          });
        }
        final level = HomeChatReasoningLevelLabel.parse(args['level']) ?? _invalid();
        return change(
          level.label,
          () => settings.saveDefault(HomeChatModelSelection(reasoningLevel: level)),
          values: {'level': level.name},
        );
      case AppAction.memoryPreferences:
      case AppAction.setMemory:
        final store = await AgentMemoryStore.current() ?? _missing();
        final current = await store.settings();
        if (action == AppAction.memoryPreferences) {
          return _Prepared.read({'capture': current.capture, 'recall': current.recall});
        }
        if (args.isEmpty) _invalid();
        final capture = args['capture'] as bool?, recall = args['recall'] as bool?;
        return change(
          [
            if (capture != null) '${capture ? '开启' : '关闭'}自动记忆，已有记忆保留。',
            if (recall != null) '${recall ? '允许' : '停止'}在后续回答中引用已有记忆。',
          ].join('\n'),
          () => store.configure(capture: capture, recall: recall),
          confirm: capture == true && !current.capture || recall == true && !current.recall,
          revision: [current.capture, current.recall],
        );
      case AppAction.renameProfile:
        final store = service.profiles;
        if (title.characters.length > PiProfile.maxNicknameLength ||
            title.length > PiProfile.maxNicknameCodeUnits) {
          _invalid();
        }
        if (!await store.refresh()) _missing('未能核对个人资料。');
        final user = store.value;
        return change(
          '将昵称从「${user.displayName}」改为「$title」，同步到本人账号。',
          () => store.save(
            PiProfile(nickname: title, avatarBytes: user.avatarBytes, revision: user.revision),
          ),
          revision: user.revision,
        );
      case AppAction.products:
      case AppAction.markProductRead:
        final store = service.messages;
        if (store.messages.isEmpty) await store.refresh();
        if (store.messages.isEmpty && store.failed) _missing('产品消息暂时不可用。');
        if (action == AppAction.products) {
          return list(
            store.messages.map(
              (m) => <String, dynamic>{
                'key': m.id,
                'title': m.title,
                'unread': store.isUnread(m),
                'published': m.publishedAt.toIso8601String(),
              },
            ),
          );
        }
        final message = store.messages.where((m) => m.id == key).firstOrNull ?? _missing();
        return change(message.title, () async {
          await store.markRead(key);
          if (store.isUnread(message)) _missing('未能更新已读状态。');
        });
      case AppAction.tools:
      case AppAction.visibleTool:
      case AppAction.enableTool:
        final cloud = service.cloud;
        await cloud.loadBuiltinSkillSettings();
        final controls = cloud.builtinSkillSettings.value ?? _missing();
        final menu = cloud.menuOverrides.value ?? _missing();
        final entries = builtinAgentCatalog.entries.where(
          (e) => controls.containsKey(e.key) && cloud.toolAvailable(e.key),
        );
        if (action == AppAction.tools) {
          return list(
            entries.map(
              (e) => <String, dynamic>{
                'key': e.key,
                'title': e.value.name,
                'enabled': controls[e.key],
                if (e.value.parentId != null) 'parent': e.value.parentId,
                'visible': toolMenuVisible('builtin:${e.key}', menu),
              },
            ),
          );
        }
        final item = entries.where((e) => e.key == key).firstOrNull ?? _missing();
        final owner = item.value.parentId;
        if (enabled && owner != null && controls[owner] != true) _missing('请先启用所属插件。');
        if (action == AppAction.visibleTool) {
          if (enabled && controls[key] != true) _missing('此项尚未启用。');
          return change(item.value.name, () => cloud.setToolVisible('builtin:$key', enabled));
        }
        return change(
          '${enabled ? '启用' : '停用'}本人账号中的「${item.value.name}」。${item.value.plugin ? '所属技能的可用性也会随之变化。' : ''}',
          () => cloud.setBuiltinSkillEnabled(key, enabled),
          revision: controls[key],
        );
      default:
        _invalid();
    }
  }
}
