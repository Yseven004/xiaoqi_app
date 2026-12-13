import 'package:flutter/material.dart';

import 'learning_controls.dart';
import 'learning_glyph.dart';
import '../models/book_library_item.dart';
import '../services/learning_space_store.dart';

const learningTaskDeleteColor = Color(0xFFB3261E);

List<BookLibraryItem> orderedReadingTaskBooks(
  List<BookLibraryItem> books,
  List<LearningTask> tasks,
) {
  final byId = {for (final item in books) item.book.id: item};
  final assigned = tasks.map((task) => task.bookId).whereType<int>().toSet();
  final pinned = tasks
      .where((task) => task.isPinned)
      .map((task) => task.bookId)
      .whereType<int>()
      .toSet();
  return [
    for (final id in pinned) ?byId[id],
    for (final item in books)
      if (assigned.contains(item.book.id) && !pinned.contains(item.book.id))
        item,
  ];
}

Future<bool> confirmTaskRemoval(
  BuildContext context,
  LearningSpaceStore store,
  List<LearningTask> tasks,
) async {
  final ids = tasks.map((t) => t.id).toSet();
  var changed = false;
  while (context.mounted) {
    final impact = await store.removalImpact(ids);
    if (!context.mounted) return false;
    bool trash = false;
    final answer = await showDialog<bool>(
      context: context,
      requestFocus: false,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => LearningTheme(
          child: AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 32,
              vertical: 18,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            contentPadding: const EdgeInsets.fromLTRB(20, 5, 20, 10),
            titleTextStyle: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
              color: Colors.black,
            ),
            contentTextStyle: const TextStyle(
              color: Colors.black54,
              fontSize: 13,
            ),
            title: Text(
              tasks.length == 1
                  ? '删除「${tasks.single.title}」？'
                  : '删除 ${ids.length} 个任务？',
            ),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (changed) const Text('关联内容已变化，请重新确认。'),
                if (impact.books == 0)
                  const Text('删除后，任务将从学习空间移除。')
                else ...[
                  Text('关联 ${impact.books} 本笔记本、 ${impact.notes} 篇笔记'),
                  const SizedBox(height: 12),
                  for (final value in [false, true]) ...[
                    if (value)
                      const Divider(height: 1, color: Color(0xffeeeeee)),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      selected: trash == value,
                      title: Text(
                        value ? '一起移入回收站' : '保留笔记本',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: Colors.black,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: Text(
                        value ? '可在回收站恢复笔记本和笔记' : '解除关联，仍可在全部笔记中查看',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                      trailing: trash == value
                          ? const CircleAvatar(
                              radius: 9,
                              backgroundColor: Colors.black,
                              child: LearningGlyph(
                                Mark.check,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              Icons.circle_outlined,
                              size: 19,
                              color: Colors.black54,
                            ),
                      onTap: () => update(() => trash = value),
                    ),
                  ],
                ],
              ],
            ),
            actionsPadding: const EdgeInsets.fromLTRB(18, 4, 18, 17),
            actions: [
              Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0xffeeeeee),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 6,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: learningTaskDeleteColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      onPressed: () => Navigator.pop(dialog, trash),
                      child: Text(
                        trash
                            ? '删除任务并移入回收站'
                            : impact.books == 0
                            ? '删除任务'
                            : '仅删除任务',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (answer == null || !context.mounted) return false;
    try {
      await store.removeTasks(
        ids,
        trash: answer,
        fingerprint: impact.fingerprint,
      );
      return true;
    } on TaskImpactChanged {
      changed = true;
    }
  }
  return false;
}
