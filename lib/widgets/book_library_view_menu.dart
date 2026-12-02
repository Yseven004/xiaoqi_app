import 'package:flutter/material.dart';

import '../config/book_flow_theme.dart';
import '../models/book_library_query.dart';

class BookLibraryViewMenu extends StatelessWidget {
  const BookLibraryViewMenu({
    super.key,
    required this.mode,
    required this.onSelected,
    this.onOpened,
  });

  final BookLibraryViewMode mode;
  final ValueChanged<BookLibraryViewMode> onSelected;
  final VoidCallback? onOpened;

  @override
  Widget build(BuildContext context) => PopupMenuButton<BookLibraryViewMode>(
    tooltip: '展示方式',
    position: PopupMenuPosition.under,
    offset: const Offset(0, 5),
    constraints: const BoxConstraints(minWidth: 120, maxWidth: 132),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    color: BookFlowTheme.surface,
    surfaceTintColor: Colors.transparent,
    elevation: 8,
    onOpened: onOpened,
    onSelected: onSelected,
    itemBuilder: (_) => [
      bookLibraryPopupOption(
        value: BookLibraryViewMode.grid,
        label: '双列展示',
        icon: Icons.grid_view_rounded,
        selected: mode == BookLibraryViewMode.grid,
      ),
      bookLibraryPopupOption(
        value: BookLibraryViewMode.learningList,
        label: '列表展示',
        icon: Icons.view_list_rounded,
        selected: mode == BookLibraryViewMode.learningList,
      ),
    ],
    child: SizedBox(
      width: 48,
      height: 48,
      child: Icon(
        mode == BookLibraryViewMode.grid
            ? Icons.grid_view_rounded
            : Icons.view_list_rounded,
        color: BookFlowTheme.inkSecondary,
        size: 21,
      ),
    ),
  );
}

PopupMenuItem<T> bookLibraryPopupOption<T>({
  required T value,
  required String label,
  required IconData icon,
  required bool selected,
}) => PopupMenuItem<T>(
  value: value,
  height: 48,
  padding: const EdgeInsets.symmetric(horizontal: 4),
  child: DecoratedBox(
    decoration: BoxDecoration(
      color: selected ? const Color(0xFFF2F2F2) : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          Icon(
            icon,
            size: 19,
            color: selected ? BookFlowTheme.ink : BookFlowTheme.inkSecondary,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: BookFlowTheme.ink,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);
