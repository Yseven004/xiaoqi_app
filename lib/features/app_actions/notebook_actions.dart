part of 'app_action_service.dart';

extension _NotebookActions on _Operation {
  Future<_Prepared> notes() async {
    _Data summary(Note note) => {
      'id': note.id,
      'title': note.title,
      'pinned': note.isPinned,
      if (note.notebookId != null) 'notebookId': note.notebookId,
    };
    switch (action) {
      case AppAction.listNotebooks:
        final state = switch (args['state']) {
          'trash' => 'deleted',
          'archived' => 'archived',
          null || 'active' => 'active',
          _ => _invalid(),
        };
        return list(
          (await db.queryNotebooks(status: state, taskId: args['taskId'])).map(
            (b) => <String, dynamic>{
              'id': b.id,
              'title': b.name,
              'default': b.isDefault,
              'pinned': b.isPinned,
              'home': b.showsOnHome,
              'count': b.noteCount,
              if (b.taskId != null) 'taskId': b.taskId,
            },
          ),
        );
      case AppAction.newNotebook:
        return _Prepared.write(title, () async {
          final book = await db.saveTaskNotebook(name: title, taskId: args['taskId']);
          return {'id': book.id, 'title': book.name};
        });
      case AppAction.purgeNotebook:
      case AppAction.restoreNotebook:
        final item =
            (await db.queryNotebooks(
              status: 'deleted',
            )).where((b) => b.id == id).firstOrNull ??
            _missing();
        if (action == AppAction.purgeNotebook) {
          if (item.isDefault) _missing('默认笔记本受保护。');
          return change(
            '永久删除回收站中「${item.name}」及对应笔记，无法撤销。',
            () => db.permanentlyDeleteNotebooks([id]),
            revision: item.updatedAt,
          );
        }
        return change(item.name, () => db.restoreNotebook(id));
      case AppAction.listNotes:
      case AppAction.renameNotebook:
      case AppAction.pinNotebook:
      case AppAction.homeNotebook:
      case AppAction.archiveNotebook:
      case AppAction.trashNotebook:
        final book = await db.getNotebookById(id) ?? _missing();
        if (action == AppAction.listNotes) {
          return list((await db.queryNotesByNotebook(id)).map(summary));
        }
        if (book.isDefault &&
            const {
              AppAction.renameNotebook,
              AppAction.archiveNotebook,
              AppAction.trashNotebook,
            }.contains(action)) {
          _missing('默认笔记本受保护。');
        }
        if (!book.isActive &&
            const {AppAction.pinNotebook, AppAction.homeNotebook}.contains(action)) {
          _missing('请先取消归档。');
        }
        switch (action) {
          case AppAction.renameNotebook:
            return change(
              book.name,
              () => db.editNotebookIdentity(notebookId: id, name: title),
            );
          case AppAction.pinNotebook:
            return change(book.name, () => db.setNotebookPinned(id, enabled));
          case AppAction.homeNotebook:
            return change(book.name, () => db.setNotebooksHome([id], enabled));
          case AppAction.archiveNotebook:
            return change(book.name, () => db.setNotebookArchived(id, enabled));
          case AppAction.trashNotebook:
            final notes = await db.queryNotesByNotebook(id);
            return change(
              '将「${book.name}」和其中的 ${book.noteCount} 篇笔记移入回收站，保留 30 天。',
              () => db.deleteNotebook(id),
              revision: [
                book.updatedAt,
                for (final n in notes) [n.id, n.updatedAt],
              ],
            );
          default:
            _invalid();
        }
      case AppAction.excerptDefault:
      case AppAction.captureQuote:
        final scope = await DatabaseService.currentPrivateNoteScope() ?? _missing();
        final taskId = service.learningTaskId;
        final selected = args['id'] as int?;
        final target = selected != null
            ? await db.getNoteById(selected)
            : await db.defaultExcerptNote(scope: scope, taskId: taskId);
        if (action == AppAction.excerptDefault) {
          return _Prepared.read({
            'note': target == null ? null : summary(target),
            'taskId': taskId,
          });
        }
        if (target == null || !acceptsChatExcerpt(target)) {
          _missing('请先选择要记入的普通笔记，不能自行新建或换目标。');
        }
        final last = service.previousAnswer;
        if (last == null ||
            last.isUser ||
            last.isDeletedMarker ||
            last.isIncomplete ||
            last.agentTaskPending) {
          _missing('找不到上一条已完成的回复，请在聊天中选中原文记笔记。');
        }
        // Only an exact, unambiguous passage in this branch's visible answer
        // can become a capture. The model supplies neither source nor offsets.
        final visible = visibleChatAssistantText(last.text);
        final quote = args['quote'] as String;
        final start = visible.indexOf(quote);
        if (start < 0 || visible.indexOf(quote, start + 1) >= 0) {
          _missing('找不到唯一的连续原文，请在聊天中选中后记笔记。');
        }
        final end = start + quote.length;
        return _Prepared.write(target.title, () async {
          ensureActive();
          final receipt = await db.captureSelection(
            scope: scope,
            taskId: taskId,
            target: target,
            selectionStart: start,
            selectionEnd: end,
            allowed: () => service.active() && command.available(service.enabled),
            messageHash: sha256.convert(utf8.encode(last.text)).toString(),
            request: ChatNoteCaptureRequest(
              conversationId: service.conversationId,
              messageId: last.id,
              kind: ChatNoteCaptureKind.selection,
              capturedAt: DateTime.now(),
              text: visible.substring(start, end),
            ),
          );
          return {'note': summary(receipt.note), 'alreadyCaptured': receipt.replayed};
        });
      case AppAction.trashedNotes:
        return list((await db.queryDeletedNotes()).map(summary));
      case AppAction.purgeNote:
      case AppAction.restoreNote:
        final note =
            (await db.queryDeletedNotes()).where((n) => n.id == id).firstOrNull ?? _missing();
        if (action == AppAction.purgeNote) {
          return change(
            '永久删除回收站中的「${note.title}」，无法撤销。',
            () => db.permanentlyDeleteNotes([id]),
            revision: note.updatedAt,
          );
        }
        return change(note.title, () => db.restoreNotes([id]));
      default:
        break;
    }
    final note = await db.getNoteById(id) ?? _missing();
    if (note.isDeleted != 0) _missing('请先从回收站恢复笔记。');
    switch (action) {
      case AppAction.noteRelations:
        final links = await db.queryLinkedNotes(id);
        final incoming = await db.queryBacklinks(id);
        return list([
          for (final n in links)
            if (n.isDeleted == 0) {...summary(n), 'direction': 'out'},
          for (final n in incoming)
            if (n.isDeleted == 0) {...summary(n), 'direction': 'in'},
        ]);
      case AppAction.noteAttachments:
        return list(
          (await db.queryNoteAttachments(id)).map(
            (r) => <String, dynamic>{
              'name': r.name,
              'kind': r.kind,
              'inline': r.isInline,
              'position': r.position,
            },
          ),
        );
      case AppAction.noteComments:
      case AppAction.commentNote:
      case AppAction.editNoteComment:
      case AppAction.deleteNoteComment:
        if (!canOpenNoteEditor(note)) _missing('请指定一篇普通笔记。');
        return comments(note);
      case AppAction.shareNotePdf:
        final share = service.shareNotePdf;
        if (share == null || !canOpenNoteEditor(note)) _missing('该笔记暂不能导出 PDF。');
        return _Prepared.write(
          '导出「${note.title}」的图文和批注为 PDF，打开系统分享面板，由你选择是否发送和接收方。',
          () async {
            ensureActive();
            final opened = await share(id, note.updatedAt);
            if (opened == null) throw _Cancelled();
            if (!opened) _missing('未能打开分享面板，请检查笔记版本和系统分享权限。');
            return {'message': '已交给系统分享面板。无法确认接收或送达。'};
          },
          revision: note.updatedAt,
          confirm: true,
        );
      case AppAction.pinNote:
        return change(note.title, () => db.setNotePinned(id, enabled));
      case AppAction.relateNotes:
        final other = args['otherId'] as int;
        if (id == other || (await db.getNoteById(other))?.isDeleted != 0) _missing();
        return change(
          note.title,
          () => enabled
              ? db.addNoteRelation(noteId: id, relatedNoteId: other)
              : db.removeNoteRelation(noteId: id, relatedNoteId: other),
        );
      case AppAction.trashNote:
        return change(
          '将笔记「${note.title}」移入回收站。',
          () => db.softDelete(id),
          revision: note.updatedAt,
        );
      case AppAction.noteVersions:
        return list(
          (await db.queryNoteBodyVersions(
            id,
          )).map((v) => <String, dynamic>{'versionId': v.id, 'time': v.updatedAt}),
        );
      case AppAction.readNoteVersion:
        final old = await db.previewNoteBodyVersion(id, args['versionId']);
        return pageText(old.content, extra: {'time': old.updatedAt, 'title': old.title});
      case AppAction.restoreNoteVersion:
        final version =
            (await db.queryNoteBodyVersions(
              id,
            )).where((v) => v.id == args['versionId']).firstOrNull ??
            _missing();
        return change(
          '把「${note.title}」恢复到 ${version.updatedAt} 的版本，当前正文将归入版本历史。',
          () => db.restoreNoteBodyVersion(id, version.id, currentUpdatedAt: note.updatedAt),
          revision: note.updatedAt,
        );
      default:
        _invalid();
    }
  }

  Future<_Prepared> comments(Note note) async {
    final body = (args['body'] as String? ?? '').trim();
    if (action == AppAction.commentNote) {
      if (note.updatedAt != args['revision']) _missing('笔记已变化，请重新读取。');
      final text = noteSelectionText(noteOperations(note.contentDelta, note.content));
      final quote = args['quote'] as String;
      final start = text.indexOf(quote);
      if (start < 0 || text.indexOf(quote, start + 1) >= 0 || quote.contains('\uFFFC')) {
        _missing('选区不存在或不唯一，请从正文中选择一段连续原文。');
      }
      return _Prepared.write(note.title, () async {
        ensureActive();
        final number = await db.addComment(
          id,
          baseRevision: note.updatedAt,
          start: start,
          end: start + quote.length,
          quote: quote,
          body: body,
        );
        return {'commentId': number};
      });
    }
    final rows = await db.listComments(id);
    if (action == AppAction.noteComments) {
      return list(
        rows.map(
          (c) => <String, dynamic>{
            'commentId': c['id'],
            'quote': c['quote'].toString().characters.take(160).toString(),
            'body': c['body'].toString().characters.take(600).toString(),
            'revision': c['updated_at'],
            'detached': c['detached'] == 1,
          },
        ),
      );
    }
    final number = args['commentId'] as int;
    final row = rows.where((v) => v['id'] == number).firstOrNull ?? _missing();
    final revision = args['revision'] as String;
    if (row['updated_at'] != revision) _missing('评论已更改，请重新读取。');
    final detail = '「${note.title}」中的评论「${row['body']}」';
    if (action == AppAction.editNoteComment) {
      return change('将$detail改为「$body」。', () async {
        await db.updateComment(
          id,
          number,
          body,
          expectedUpdatedAt: revision,
          requireMatch: true,
        );
      }, revision: [note.updatedAt, revision]);
    }
    return change(
      '删除$detail，保留笔记原文。',
      () => db.removeComment(id, number, expectedUpdatedAt: revision),
      revision: [note.updatedAt, revision],
    );
  }
}
