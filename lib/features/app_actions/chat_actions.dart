part of 'app_action_service.dart';

extension _ChatActions on _Operation {
  Future<_Prepared> chats() async {
    final history = service.history;
    if (action == AppAction.listChats) {
      return list(
        (await history.list(allBooks: true)).map(
          (c) => <String, dynamic>{
            'key': c.id,
            'title': c.title,
            'pinned': c.isPinned,
            'current': c.id == service.conversationId,
            if (c.bookId != null) 'bookId': c.bookId,
            if (c.learningTaskId != null) 'taskId': c.learningTaskId,
          },
        ),
      );
    }
    final item = await history.get(key) ?? _missing();
    final busy =
        service.isChatBusy?.call(item) == true ||
        item.latestUserMessage?.agentTaskPending == true ||
        item.latestUserMessage?.agentClarification?['status'] == 'paused';
    switch (action) {
      case AppAction.pinChat:
        return change(item.title, () => history.setPinned(key, enabled));
      case AppAction.renameChat:
        return change(item.title, () => history.rename(key, title));
      case AppAction.linkChatBook:
        if (busy ||
            item.isReadingCompanion ||
            item.learningTaskId != null ||
            key == service.conversationId) {
          _missing('当前会话、伴读或学习任务中的对话不可重新绑定。');
        }
        final number = args['bookId'] as int;
        final book = await service.books.getBook(number) ?? _missing();
        if (!enabled && item.bookId != number) _missing();
        return change(
          enabled
              ? '将「${item.title}」改为关联《${book.title}》。'
              : '解除「${item.title}」与《${book.title}》的关联。',
          () => enabled
              ? history.attachToBook(key, bookId: number, bookName: book.title)
              : history.detachFromBook(key),
          revision: item.bookId,
          confirm: enabled && item.bookId != null && item.bookId != number,
        );
      case AppAction.deleteChat:
        final remove = service.deleteChat;
        if (busy || key == service.conversationId || remove == null) {
          _missing('无法删除当前或仍在运行的会话。');
        }
        return change(
          '永久删除「${item.title}」及 ${item.nodes.length} 条对话记录，并撤销相关分享。',
          () => remove(item),
          revision: item.updatedAt.toIso8601String(),
        );
      default:
        _invalid();
    }
  }
}
