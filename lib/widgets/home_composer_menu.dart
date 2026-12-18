import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

enum ComposerMenuStyle { standard, phoneTasks, phoneTools }

/// Marks the chat area below the actual header, including any safe-area inset.
/// The overlay layout builder runs after the anchored subtree has been laid out.
class ComposerMenuViewport extends InheritedWidget {
  const ComposerMenuViewport({super.key, required super.child});

  static double topOf(BuildContext context) {
    final viewport = context
        .getElementForInheritedWidgetOfExactType<ComposerMenuViewport>()
        ?.findRenderObject();
    if (viewport is RenderBox && viewport.hasSize) {
      return viewport
          .localToGlobal(
            Offset.zero,
            ancestor: Overlay.of(context).context.findRenderObject(),
          )
          .dy;
    }
    final view = View.of(context);
    return view.padding.top / view.devicePixelRatio;
  }

  @override
  bool updateShouldNotify(ComposerMenuViewport oldWidget) => false;
}

/// Every menu is placed from the editor's actual paint bounds, including when
/// the editor grows to multiple lines. Its contents never resize the chat.
class ComposerMenuHost {
  const ComposerMenuHost({
    required this.layout,
    required this.close,
    this.onSearchFocus,
    this.editorGroup,
    this.style = ComposerMenuStyle.standard,
    this.back,
  });
  final OverlayChildLayoutInfo layout;
  final VoidCallback close;
  final ValueChanged<bool>? onSearchFocus;
  final Object? editorGroup;
  final ComposerMenuStyle style;
  bool get compact => style != ComposerMenuStyle.standard;
  final VoidCallback? back;
}

class ComposerMenuGroup {
  const ComposerMenuGroup(this.title, this.items, {this.parent});
  final String? parent;
  final String title;
  final List<ComposerMenuItem> items;
}

/// Recently used entries win ties. Untouched entries keep the store order.
List<ComposerMenuItem> frequentMenuItems(
  Iterable<ComposerMenuItem> items,
  List<String> recent,
) {
  final pending = {for (final item in items) item.id: item};
  final counts = <String, int>{};
  for (final id in recent) {
    counts[id] = (counts[id] ?? 0) + 1;
  }
  final ids = counts.keys.toList()
    ..sort((a, b) {
      final n = counts[b]!.compareTo(counts[a]!);
      return n != 0 ? n : recent.indexOf(a).compareTo(recent.indexOf(b));
    });
  return [for (final id in ids) ?pending.remove(id), ...pending.values];
}

class ComposerMenuItem {
  const ComposerMenuItem({
    required this.id,
    required this.title,
    required this.art,
    required this.select,
    this.enabled = true,
    this.detail = '',
    this.trailing,
    this.keywords = '',
    this.contextLabel = '',
    this.selected = false,
    this.longPress,
    this.expand,
    this.children,
    this.status,
  });
  final String id, title, detail, keywords;
  final Widget? trailing;
  final String contextLabel;
  final Widget art;
  final VoidCallback select;
  final bool enabled;
  final bool selected;
  final ValueChanged<BuildContext>? longPress;
  final VoidCallback? expand;
  final List<ComposerMenuItem>? children;
  final Widget? status;

  bool matches(String q) =>
      [title, detail, keywords].any((s) => s.toLowerCase().contains(q));
}

class ComposerMenuAction extends StatelessWidget {
  const ComposerMenuAction(
    this.label,
    this.icon,
    this.onTap, {
    this.more = false,
    this.compact = false,
    super.key,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool more;
  final bool compact;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSurface,
      minimumSize: Size(48, compact ? 48 : 52),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    child: Row(
      mainAxisAlignment: more
          ? MainAxisAlignment.start
          : MainAxisAlignment.center,
      children: [
        Icon(icon, size: compact ? 18 : 20),
        SizedBox(width: compact ? 7.2 : 8),
        Flexible(
          fit: more ? FlexFit.tight : FlexFit.loose,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 13.5 : 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (more) const Icon(PhosphorIconsRegular.caretRight, size: 16),
      ],
    ),
  );
}

class ComposerMenuPanel extends StatefulWidget {
  const ComposerMenuPanel({
    required this.host,
    required this.title,
    required this.groups,
    this.footer = const [],
    this.status = const [],
    this.emptyArt = 'found',
    this.searchGroups = const [],
    this.onSearch,
    super.key,
  });
  final ComposerMenuHost host;
  final String title, emptyArt;
  final List<ComposerMenuGroup> groups, searchGroups;
  final List<Widget> footer, status;
  final VoidCallback? onSearch;
  @override
  State<ComposerMenuPanel> createState() => _ComposerMenuPanelState();
}

class _ComposerMenuPanelState extends State<ComposerMenuPanel>
    with WidgetsBindingObserver {
  static const _limit = 5;
  bool get _phone => widget.host.compact;
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _pages = <({String title, String? owner, double offset})>[];
  bool _searching = false, _hadKeyboard = false;
  double _beforeSearch = 0;
  // Only a deliberate handle drag overrides the natural, content-sized height.
  ({Size screen, double initial, double height})? _resize;

  String get _query => _search.text.trim().toLowerCase();
  String? get _group => _pages.firstOrNull?.title;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _focusChanged() {
    widget.host.onSearchFocus?.call(_focus.hasFocus);
  }

  @override
  void didChangeMetrics() {
    if (!mounted || !_searching) return;
    final inset = View.of(context).viewInsets.bottom;
    setState(() {});
    if (inset > 0) _hadKeyboard = true;
    if (inset == 0 && _hadKeyboard) {
      _hadKeyboard = false;
      if (_query.isEmpty) _back();
    }
  }

  double get _offset => _scroll.hasClients ? _scroll.offset : 0;
  void _jump(double offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
      }
    });
  }

  void _all(String title, {String? owner}) {
    setState(() => _pages.add((title: title, owner: owner, offset: _offset)));
    _jump(0);
  }

  void _startSearch() {
    _beforeSearch = _offset;
    _hadKeyboard = false;
    setState(() => _searching = true);
    widget.onSearch?.call();
    _focus.requestFocus();
  }

  void _back() {
    if (_searching) {
      _focus.unfocus();
      _search.clear();
      setState(() => _searching = false);
      _jump(_beforeSearch);
    } else if (_pages.isNotEmpty) {
      final page = _pages.removeLast();
      setState(() {});
      _jump(page.offset);
    } else {
      (widget.host.back ?? widget.host.close)();
    }
  }

  List<Widget> _rows() {
    final rows = <Widget>[];
    final q = _query;
    final all = widget.groups.where((g) => _group == null || _group == g.title);
    final owner = _pages.lastOrNull?.owner;
    if (owner != null) {
      final item = all
          .expand((g) => g.items)
          .where((v) => v.id == owner)
          .firstOrNull;
      for (final child in item?.children ?? const <ComposerMenuItem>[]) {
        if (child.matches(q)) rows.add(_ItemRow(child));
      }
    } else {
      final shownChildren = <String>{};
      for (final group in [
        ...all,
        if (_searching)
          ...widget.searchGroups.where(
            (g) => _group == null || g.parent == _group,
          ),
      ]) {
        final items = q.isEmpty
            ? group.items
            : group.items
                  .where((e) => e.matches(q) && !shownChildren.contains(e.id))
                  .toList();
        if (items.isEmpty) continue;
        final preview = !_searching && _group == null;
        final limited = preview && items.length > _limit;
        if ((_group == null || _searching) &&
            (group.title != widget.title || _searching)) {
          rows.add(
            _Heading(
              group.title,
              limited ? () => _all(group.title) : null,
              style: widget.host.style,
            ),
          );
        }
        for (final item in limited ? items.take(_limit) : items) {
          rows.add(
            _ItemRow(
              item,
              key: ValueKey(item.id),
              showContext: _searching,
              style: widget.host.style,
            ),
          );
          if (item.status != null) rows.add(item.status!);
          final children = item.children;
          if (children == null) continue;
          for (final child in _searching ? children : children.take(_limit)) {
            if (_searching) shownChildren.add(child.id);
            rows.add(_ItemRow(child, nested: true, key: ValueKey(child.id)));
          }
          if (!_searching && children.length > _limit) {
            rows.add(
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 42),
                  child: TextButton(
                    onPressed: () => _all(group.title, owner: item.id),
                    child: Text('查看全部 ${children.length} 项  ›'),
                  ),
                ),
              ),
            );
          }
        }
      }
    }
    if (!_searching) rows.addAll(widget.status);
    if (rows.isEmpty && (!_searching || q.isNotEmpty)) {
      rows.add(
        _EmptyMenu(
          art: _searching ? 'found' : widget.emptyArt,
          text: _searching ? '没有找到相关内容' : '还没有${widget.title}',
        ),
      );
    }
    return rows;
  }

  Widget _header(BuildContext context) {
    final owner = _pages.lastOrNull?.owner;
    final title = owner == null
        ? (_group == null ? widget.title : '全部$_group')
        : widget.groups
                  .expand((g) => g.items)
                  .where((e) => e.id == owner)
                  .firstOrNull
                  ?.title ??
              widget.title;
    return Row(
      children: [
        if (_pages.isNotEmpty || widget.host.back != null)
          IconButton(
            tooltip: '返回上一级',
            onPressed: _back,
            icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 21),
          )
        else
          const SizedBox(width: 16),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: _phone ? 15.3 : 17,
                fontWeight: !_phone && widget.title == '快捷操作' && _group == null
                    ? FontWeight.w500
                    : FontWeight.w600,
              ),
            ),
          ),
        ),
        IconButton(
          tooltip:
              '搜索${_group ?? (widget.title == "快捷操作" ? "工具" : widget.title)}',
          onPressed: _startSearch,
          icon: Icon(
            PhosphorIconsRegular.magnifyingGlass,
            size: _phone ? 20 : 22,
          ),
        ),
        IconButton(
          tooltip: '关闭菜单',
          onPressed: widget.host.close,
          icon: Icon(PhosphorIconsRegular.x, size: _phone ? 19 : 21),
        ),
        const SizedBox(width: 3),
      ],
    );
  }

  Widget _field(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: '退出搜索',
        onPressed: _back,
        icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 20),
      ),
      Expanded(
        child: TextField(
          controller: _search,
          focusNode: _focus,
          textInputAction: TextInputAction.search,
          onChanged: (_) {
            setState(() {});
            _jump(0);
          },
          decoration: InputDecoration(
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            isCollapsed: true,
            filled: false,
            hintText:
                '搜索${_group ?? (widget.title == "快捷操作" ? "工具" : widget.title)}',
          ),
          style: const TextStyle(fontSize: 16),
        ),
      ),
      if (_search.text.isNotEmpty)
        IconButton(
          tooltip: '清空搜索',
          onPressed: () {
            setState(_search.clear);
            _focus.requestFocus();
          },
          icon: const Icon(PhosphorIconsRegular.xCircle, size: 19),
        ),
      IconButton(
        tooltip: '关闭菜单',
        onPressed: widget.host.close,
        icon: const Icon(PhosphorIconsRegular.x, size: 20),
      ),
    ],
  );

  Widget _body(BuildContext context, double height, {required bool expanded}) {
    final phoneTools = widget.host.style == ComposerMenuStyle.phoneTools;
    final hasFooter = widget.footer.isNotEmpty && _pages.isEmpty && !_searching;
    final compact =
        height < (hasFooter ? 145 : 95) ||
        MediaQuery.textScalerOf(context).scale(16) > 24;
    final divider = Divider(
      height: 1,
      indent: 12,
      endIndent: 12,
      color: Theme.of(context).dividerColor.withValues(alpha: .16),
    );
    final header = [
      if (!_searching) ...[
        if (phoneTools) const SizedBox(height: 2),
        _header(context),
        if (_phone || widget.title != '快捷操作' || _pages.isNotEmpty) divider,
      ],
    ];
    final footer = [
      if (hasFooter) ...[
        divider,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              for (final (i, action) in widget.footer.indexed) ...[
                if (i > 0)
                  SizedBox(
                    height: _phone ? 18 : 20,
                    width: 1,
                    child: const VerticalDivider(width: 1),
                  ),
                Expanded(child: action),
              ],
            ],
          ),
        ),
      ],
    ];
    final items = [if (compact) ...header, ..._rows(), if (compact) ...footer];
    final list = Scrollbar(
      controller: _scroll,
      thumbVisibility: _phone ? true : null,
      child: ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        primary: false,
        padding: phoneTools
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 1)
            : _phone
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
            : const EdgeInsets.fromLTRB(8, 3, 8, 7),
        itemCount: items.length,
        itemBuilder: (context, i) => items[i],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...header,
        Flexible(fit: expanded ? FlexFit.tight : FlexFit.loose, child: list),
        if (!compact) ...footer,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final info = host.layout;
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final h = info.overlaySize.height;
    final media = MediaQuery.of(context);
    final view = View.of(context);
    final inset = view.viewInsets.bottom / view.devicePixelRatio;
    final keyboard = _searching && inset > 0;
    const gap = 8.0;
    final bottom = keyboard ? inset + 12 : h - anchor.top + gap;
    final safe = h - bottom - media.viewPadding.top - 4;
    // Allow a fourth shortcut while keeping the composer in the lower half.
    final maxHeight = widget.title == '快捷操作' && !_searching
        ? math.min(520.0, h * .41)
        : h * .35;
    final cap = math.min(maxHeight, math.max(0.0, h * .5 - bottom));
    final available = math.max(0.0, safe - (_searching ? 58 : 0));
    if (anchor.isEmpty || safe < 1) return const SizedBox.shrink();
    final initial = math.min(available, keyboard || cap < 100 ? h * .35 : cap);
    final limit = _searching
        ? available
        : (h - bottom - ComposerMenuViewport.topOf(context) - gap).clamp(
            0.0,
            available,
          );
    final resize = !_searching && _resize?.screen == info.overlaySize
        ? _resize
        : null;
    final height = math.min(resize?.height ?? initial, limit);

    void adjust(double delta) {
      // Read the actual panel height on first drag, including short lists.
      final active = _resize?.screen == info.overlaySize ? _resize : null;
      final current = math.min(active?.height ?? context.size!.height, limit);
      final floor = math.min(initial, active?.initial ?? current);
      final next = (current + delta).clamp(floor, limit);
      setState(() {
        _resize = next <= floor
            ? null
            : (screen: info.overlaySize, initial: floor, height: next);
      });
    }

    Widget menu() {
      final body = _body(context, height, expanded: resize != null);
      if (_searching || height < 44) return body;
      // The list never owns the resize gesture, even at its scroll limits.
      return Stack(
        alignment: Alignment.topCenter,
        children: [
          body,
          Positioned(
            top: 0,
            child: _MenuHandle(
              width: (anchor.width - 202).clamp(32.0, 88.0),
              adjust: adjust,
            ),
          ),
        ],
      );
    }

    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget surface(Widget child, {Key? key}) => Material(
      key: key,
      color: dark ? const Color(0xff232426) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0x30232931),
      elevation: 4,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_phone ? 16 : 18),
        side: BorderSide(
          color: dark ? const Color(0xff434549) : const Color(0xffe3e5e9),
          width: .8,
        ),
      ),
      child: child,
    );
    return Positioned(
      left: anchor.left,
      width: anchor.width,
      bottom: bottom,
      child: PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _back();
        },
        child: TapRegion(
          groupId: host.editorGroup,
          onTapOutside: (_) {
            if (ModalRoute.isCurrentOf(context) != false) host.close();
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (height > 0 && (!_searching || _query.isNotEmpty))
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height),
                  child: surface(
                    menu(),
                    key: const ValueKey('home-composer-capability-panel'),
                  ),
                ),
              if (_searching) ...[
                if (_query.isNotEmpty) const SizedBox(height: 8),
                surface(
                  _field(context),
                  key: const ValueKey('composer-menu-search'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuHandle extends StatelessWidget {
  const _MenuHandle({required this.width, required this.adjust});

  final double width;
  final ValueChanged<double> adjust;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '调整菜单高度',
    onIncrease: () => adjust(48),
    onDecrease: () => adjust(-48),
    child: GestureDetector(
      key: const ValueKey('composer-menu-handle'),
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragUpdate: (details) => adjust(-details.delta.dy),
      child: SizedBox(
        width: width,
        height: 32,
        child: Align(
          alignment: const Alignment(0, -.5),
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: .23),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, this.all, {required this.style});
  final ComposerMenuStyle style;
  bool get compact => style != ComposerMenuStyle.standard;
  final String title;
  final VoidCallback? all;
  @override
  Widget build(BuildContext context) => Padding(
    padding: compact
        ? const EdgeInsets.only(left: 8)
        : const EdgeInsets.only(left: 9, top: 5),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: switch (style) {
          ComposerMenuStyle.phoneTools => 20,
          ComposerMenuStyle.phoneTasks => 24,
          ComposerMenuStyle.standard => 36,
        },
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: compact ? 12.5 : 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          if (all != null)
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              onPressed: all,
              child: Row(
                children: [
                  Semantics(
                    label: '查看全部$title',
                    excludeSemantics: true,
                    child: const Text('查看全部'),
                  ),
                  const SizedBox(
                    width: 48,
                    child: Icon(PhosphorIconsRegular.caretRight, size: 15),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}

class _ItemRow extends StatelessWidget {
  const _ItemRow(
    this.item, {
    this.nested = false,
    this.style = ComposerMenuStyle.standard,
    this.showContext = false,
    super.key,
  });
  final ComposerMenuItem item;
  final bool nested;
  final ComposerMenuStyle style;
  final bool showContext;
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final open = item.children != null || item.status != null;
    final compact = style != ComposerMenuStyle.standard;
    final phoneTool = style == ComposerMenuStyle.phoneTools;
    final description = showContext && item.contextLabel.isNotEmpty
        ? item.contextLabel
        : item.detail;
    final titleSize = compact
        ? 13.0
        : nested
        ? 14.0
        : 15.5;
    // Keep the icon column aligned, regardless of where a tool was installed.
    final artSlot = switch (style) {
      ComposerMenuStyle.phoneTools => const Size.square(24),
      ComposerMenuStyle.phoneTasks => const Size(24, 30),
      ComposerMenuStyle.standard =>
        nested ? const Size.square(22) : const Size(40, 36),
    };
    final gap = compact
        ? 8.0
        : nested
        ? 10.0
        : 12.0;
    return Container(
      margin: nested ? const EdgeInsets.only(left: 32) : EdgeInsets.zero,
      decoration: nested
          ? BoxDecoration(
              border: Border(left: BorderSide(color: color.outlineVariant)),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              enabled: item.enabled,
              selected: item.selected,
              button: true,
              child: Opacity(
                opacity: item.enabled ? 1 : .5,
                child: Material(
                  color: item.selected
                      ? color.onSurface.withValues(alpha: .06)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: item.enabled ? item.select : null,
                    onLongPress: !item.enabled || item.longPress == null
                        ? null
                        : () => item.longPress!(context),
                    borderRadius: BorderRadius.circular(10),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: phoneTool ? 40 : 48,
                      ),
                      child: Padding(
                        padding: compact
                            ? const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              )
                            : EdgeInsets.fromLTRB(nested ? 15 : 9, 5, 8, 5),
                        child: Row(
                          children: [
                            ExcludeSemantics(
                              child: SizedBox.fromSize(
                                size: artSlot,
                                child: phoneTool
                                    ? item.art
                                    : Center(child: item.art),
                              ),
                            ),
                            SizedBox(width: gap),
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, box) {
                                  final title = Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: titleSize,
                                      letterSpacing: compact ? 0 : null,
                                      height: compact ? 1.38 : null,
                                      fontWeight: nested
                                          ? FontWeight.w400
                                          : FontWeight.w500,
                                      color: color.onSurface,
                                    ),
                                  );
                                  if (description.isEmpty) return title;
                                  return Row(
                                    children: [
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth:
                                              box.maxWidth *
                                              (compact ? .48 : .57),
                                        ),
                                        child: title,
                                      ),
                                      SizedBox(width: compact ? 7 : 12),
                                      Expanded(
                                        child: _MenuDescription(
                                          key: ValueKey(description),
                                          text: description,
                                          compact: compact,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            if (item.trailing case final trailing?)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: trailing,
                              ),
                            if (item.selected)
                              const Padding(
                                padding: EdgeInsets.only(left: 6),
                                child: Icon(PhosphorIconsBold.check, size: 18),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (item.expand != null)
            Semantics(
              expanded: open,
              child: IconButton(
                tooltip: '${open ? "收起" : "展开"}${item.title}',
                onPressed: item.expand,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: AnimatedRotation(
                  turns: open ? .25 : 0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  child: const Icon(PhosphorIconsRegular.caretRight, size: 17),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyMenu extends StatelessWidget {
  const _EmptyMenu({required this.art, required this.text});
  final String art, text;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: (MediaQuery.sizeOf(context).height * .20 - 108).clamp(84.0, 154.0),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: Image.asset(
            'assets/pi/$art.png',
            width: 96,
            height: 96,
            excludeFromSemantics: true,
          ),
        ),
        Text(
          text,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 14,
          ),
        ),
      ],
    ),
  );
}

class _MenuDescription extends StatefulWidget {
  const _MenuDescription({
    super.key,
    required this.text,
    required this.compact,
  });

  final String text;
  final bool compact;

  @override
  State<_MenuDescription> createState() => _MenuDescriptionState();
}

class _MenuDescriptionState extends State<_MenuDescription> {
  final _controller = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // Read extents at paint time so the first frame and width changes fade
  // only the side(s) that actually have more text.
  Shader _fade(Rect bounds) {
    final position = _controller.position;
    final edge = math.min(.25, 14 / bounds.width);
    return LinearGradient(
      colors: [
        if (position.extentBefore > .5) Colors.transparent else Colors.white,
        Colors.white,
        Colors.white,
        if (position.extentAfter > .5) Colors.transparent else Colors.white,
      ],
      stops: [0, edge, 1 - edge, 1],
    ).createShader(bounds);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, child) => ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: _fade,
      child: child,
    ),
    child: SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      physics: const ClampingScrollPhysics(),
      child: Text(
        widget.text.replaceAll(RegExp(r'[\r\n]+'), ' '),
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: widget.compact ? 12.5 : 14,
          letterSpacing: widget.compact ? 0 : null,
          height: 1.3,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .69),
        ),
      ),
    ),
  );
}
