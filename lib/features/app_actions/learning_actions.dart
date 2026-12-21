part of 'app_action_service.dart';

extension _LearningActions on _Operation {
  Future<_Prepared> learning() async {
    final store = await LearningSpaceStore.open();
    Future<LearningTask> task(int number) async =>
        (await store.tasks()).where((t) => t.id == number).firstOrNull ?? _missing();
    Future<KnowledgeBase> base(int number) async =>
        (await store.knowledgeBases()).where((b) => b.id == number).firstOrNull ?? _missing();
    switch (action) {
      case AppAction.listTasks:
        return list(
          (await store.tasks()).map(
            (t) => <String, dynamic>{
              'id': t.id,
              'title': t.title,
              'pinned': t.isPinned,
              if (t.bookId != null) 'bookId': t.bookId,
              if (t.knowledgeBaseId != null) 'baseId': t.knowledgeBaseId,
            },
          ),
        );
      case AppAction.createTask:
        return _Prepared.write(title, () async {
          final item = await store.createTask(title, description: args['description'] ?? '');
          return {'id': item.id, 'title': item.title};
        });
      case AppAction.pinTask:
        final item = await task(id);
        return change(item.title, () async {
          if (item.isPinned != enabled) await store.setTasksPinned([id], enabled);
        }, values: {'id': id, 'pinned': enabled});
      case AppAction.linkTask:
        final item = await task(id);
        final target = await base(args['baseId']);
        return change(
          '将「${item.title}」改为关联「${target.title}」。原知识库和其中的资料保留。',
          () => store.associateTask(id, target.id),
          revision: item.knowledgeBaseId,
          confirm: item.knowledgeBaseId != null && item.knowledgeBaseId != target.id,
        );
      case AppAction.removeTask:
        final item = await task(id);
        final impact = await store.removalImpact([id]);
        final trash = args['trash'] == true;
        return change(
          '移除学习任务「${item.title}」。${trash ? '同时将 ${impact.books} 本笔记本、${impact.notes} 篇笔记移入回收站。' : '保留原来的笔记本和笔记。'}',
          () => store.removeTasks([id], trash: trash, fingerprint: impact.fingerprint),
          revision: [impact.fingerprint, item.knowledgeBaseId],
        );
      case AppAction.libraryView:
      case AppAction.setLibraryView:
        final settings = BookLearningPreferences();
        if (action == AppAction.libraryView) {
          return _Prepared.read({'mode': (await settings.load()).viewMode.name});
        }
        final mode =
            BookLibraryViewMode.values.where((m) => m.name == args['mode']).firstOrNull ??
            _invalid();
        return change(
          mode.name,
          () => settings.saveViewMode(mode),
          values: {'mode': mode.name},
        );
      case AppAction.baseArt:
      case AppAction.changeBaseArt:
      case AppAction.frameBanner:
        final item = await base(id);
        final art = item.art, crop = art.banner;
        final custom = item.coverPath?.isNotEmpty == true;
        if (action == AppAction.baseArt) {
          return _Prepared.read({
            'id': id,
            'title': item.title,
            'style': custom ? '自定义' : LibraryArt.names[art.index],
            'styles': LibraryArt.names,
            'x': crop.x,
            'y': crop.y,
            'zoom': crop.zoom,
          });
        }
        if (action == AppAction.frameBanner) {
          if (args.length == 1) _invalid();
          final frame = Framing(
            (args['x'] as num?)?.toDouble() ?? crop.x,
            (args['y'] as num?)?.toDouble() ?? crop.y,
            (args['zoom'] as num?)?.toDouble() ?? crop.zoom,
          );
          return change(
            item.title,
            () => store.saveBanner(item, frame),
            values: {'x': frame.x, 'y': frame.y, 'zoom': frame.zoom},
          );
        }
        final selected = LibraryArt.names.indexOf(args['style'] as String);
        if (selected < 0) _invalid('请使用知识库封面列表中的图案名。');
        return change(
          '将「${item.title}」${custom ? "的自定义" : ""}封面换成「${LibraryArt.names[selected]}」。',
          () async {
            await store.saveKnowledgeBase(
              id: item.id,
              title: item.title,
              description: item.description,
              art: LibraryArt(selected),
            );
          },
          confirm: custom,
          revision: [item.coverPath, art.encode(), item.description],
        );
      case AppAction.listBases:
        return list(
          (await store.knowledgeBases()).map(
            (b) => <String, dynamic>{
              'id': b.id,
              'title': b.title,
              'materialCount': b.materialCount,
              if (b.categoryId != null) 'categoryId': b.categoryId,
            },
          ),
        );
      case AppAction.createBase:
      case AppAction.editBase:
        final old = action == AppAction.editBase ? await base(id) : null;
        final link = args['taskId'] == null ? null : await task(args['taskId']);
        final name = args.containsKey('title') ? title : old?.title ?? _invalid();
        final description = args['description'] as String? ?? old?.description ?? '';
        if (args['categoryId'] != null &&
            (!(await store.categories()).containsKey(args['categoryId']) ||
                args['clearCategory'] == true)) {
          _invalid();
        }
        if (old != null && args.length == 1) _invalid();
        final replacing =
            old != null && old.description.isNotEmpty && description != old.description;
        return _Prepared.write(
          [
            if (link != null) '调整「${link.title}」关联的知识库。',
            '知识库「$name」',
            if (replacing) '将原简介替换为「$description」。',
          ].join('\n'),
          () async {
            final number = await store.saveKnowledgeBase(
              id: old?.id,
              title: name,
              description: description,
              taskId: link?.id,
              categoryId: args['categoryId'],
              updateCategory: args['clearCategory'] == true,
            );
            return {'id': number, 'title': name};
          },
          revision: [link?.knowledgeBaseId, old?.title, old?.description, old?.categoryId],
          confirm: link?.knowledgeBaseId != null || replacing,
        );
      case AppAction.deleteBase:
        final current = await base(id);
        final linked = (await store.tasks())
            .where((t) => t.knowledgeBaseId == id)
            .map((t) => t.id)
            .toList();
        final materials = (await store.materials(baseId: id)).map((m) => m.id).toList();
        return change(
          '删除「${current.title}」，解除与 ${linked.length} 个任务和 ${materials.length} 份资料的关联。原资料保留。',
          () => store.deleteKnowledgeBase(id),
          revision: [current.description, linked, materials],
        );
      case AppAction.baseCategories:
        return list(
          (await store.categories()).entries.map(
            (c) => <String, dynamic>{'id': c.key, 'title': c.value},
          ),
        );
      case AppAction.createBaseCategory:
      case AppAction.renameBaseCategory:
        final existing = args['id'] as int?;
        if (existing != null && !(await store.categories()).containsKey(existing)) _missing();
        return _Prepared.write(
          title,
          () async => {'id': await store.saveCategory(title, id: existing), 'title': title},
        );
      case AppAction.deleteBaseCategory:
        final name = (await store.categories())[id] ?? _missing();
        final ids = (await store.knowledgeBases())
            .where((b) => b.categoryId == id)
            .map((b) => b.id)
            .toList();
        return change(
          '删除分类「$name」，其中的 ${ids.length} 个知识库会保留。',
          () => store.deleteCategory(id),
          revision: ids,
        );
      case AppAction.materials:
        if (args['baseId'] != null && args['taskId'] != null) _invalid();
        if (args['baseId'] != null) await base(args['baseId']);
        if (args['taskId'] != null) await task(args['taskId']);
        return list(
          (await store.materials(baseId: args['baseId'], taskId: args['taskId'])).map(
            (m) => <String, dynamic>{
              'id': m.id,
              'kind': m.kind,
              'title': m.title,
              'available': !m.unavailable,
            },
          ),
        );
      case AppAction.linkMaterials:
        final target = await base(args['baseId']);
        final ids = (args['ids'] as List).cast<int>();
        final sources = (await store.materials()).map((m) => m.id).toSet();
        if (!ids.every(sources.contains)) _missing();
        return change(target.title, () => store.associateMaterials(target.id, ids));
      case AppAction.unlinkMaterial:
        final target = await base(args['baseId']);
        final material =
            (await store.materials(baseId: target.id)).where((m) => m.id == id).firstOrNull ??
            _missing();
        return change(
          '将「${material.title}」从「${target.title}」移出。原资料保留。',
          () => store.unlinkMaterial(target.id, id),
        );
      default:
        _invalid();
    }
  }
}
