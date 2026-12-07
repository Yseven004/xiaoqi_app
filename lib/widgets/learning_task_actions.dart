import 'package:flutter/material.dart';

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
