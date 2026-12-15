import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// Every menu is placed from the editor's actual paint bounds, including when
/// the editor grows to multiple lines. Its contents never resize the chat.
class ComposerMenuHost {
  const ComposerMenuHost({
    required this.layout,
    required this.close,
    this.onSearchFocus,
    this.editorGroup,
    this.back,
  });
  final OverlayChildLayoutInfo layout;
  final VoidCallback close;
  final ValueChanged<bool>? onSearchFocus;
  final Object? editorGroup;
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
    this.detail = '',
    this.showFullDetail = false,
    this.quickActionDisabled = false,
    this.keywords = '',
    this.contextLabel = '',
    this.selected = false,
    this.longPress,
    this.expand,
    this.children,
    this.status,
  });
  final String id, title, detail, keywords;
  final bool showFullDetail;
  final bool quickActionDisabled;
  final String contextLabel;
  final Widget art;
  final VoidCallback select;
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
    super.key,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool more;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSurface,
      minimumSize: const Size(48, 52),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    child: Row(
      mainAxisAlignment: more
          ? MainAxisAlignment.start
          : MainAxisAlignment.center,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 8),
        Flexible(
          fit: more ? FlexFit.tight : FlexFit.loose,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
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
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _pages = <({String title, String? owner, double offset})>[];
  bool _searching = false, _hadKeyboard = false;
  double _beforeSearch = 0;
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
            _Heading(group.title, limited ? () => _all(group.title) : null),
          );
        }
        for (final item in limited ? items.take(_limit) : items) {
          rows.add(
            _ItemRow(item, key: ValueKey(item.id), showContext: _searching),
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
                fontSize: 17,
                fontWeight: widget.title == '快捷操作' && _group == null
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
          icon: const Icon(PhosphorIconsRegular.magnifyingGlass, size: 22),
        ),
        IconButton(
          tooltip: '关闭菜单',
          onPressed: widget.host.close,
          icon: const Icon(PhosphorIconsRegular.x, size: 21),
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

  Widget _body(BuildContext context, double height) {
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
        _header(context),
        if (widget.title != '快捷操作' || _pages.isNotEmpty) divider,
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
                  const SizedBox(
                    height: 20,
                    width: 1,
                    child: VerticalDivider(width: 1),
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
      child: ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        primary: false,
        padding: const EdgeInsets.fromLTRB(8, 3, 8, 7),
        itemCount: items.length,
        itemBuilder: (context, i) => items[i],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...header,
        Flexible(child: list),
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
    final bottom = keyboard ? inset + 12 : h - anchor.top + 8;
    final safe = h - bottom - media.viewPadding.top - 4;
    final cap = math.min(h * .35, math.max(0.0, h * .5 - bottom));
    final available = math.max(0.0, safe - (_searching ? 58 : 0));
    final height = math.min(available, keyboard || cap < 100 ? h * .35 : cap);
    if (anchor.isEmpty || safe < 1) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget surface(Widget child, {Key? key}) => Material(
      key: key,
      color: dark ? const Color(0xff232426) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0x30232931),
      elevation: 4,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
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
                    _body(context, height),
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

class _Heading extends StatelessWidget {
  const _Heading(this.title, this.all);
  final String title;
  final VoidCallback? all;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 9, top: 5),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 14,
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
    this.showContext = false,
    super.key,
  });
  final ComposerMenuItem item;
  final bool nested;
  final bool showContext;
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final disabled = item.quickActionDisabled;
    final open = item.children != null || item.status != null;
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
              selected: item.selected,
              enabled: disabled ? false : null,
              button: true,
              child: Material(
                color: item.selected
                    ? color.onSurface.withValues(alpha: .06)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  onTap: disabled ? null : item.select,
                  onLongPress: item.longPress == null
                      ? null
                      : () => item.longPress!(context),
                  borderRadius: BorderRadius.circular(10),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(nested ? 15 : 9, 5, 8, 5),
                      child: Row(
                        children: [
                          ExcludeSemantics(
                            child: SizedBox(
                              width: nested ? 22 : 40,
                              height: nested ? 22 : 36,
                              child: Center(
                                child: disabled
                                    ? Opacity(opacity: .45, child: item.art)
                                    : item.art,
                              ),
                            ),
                          ),
                          SizedBox(width: nested ? 10 : 12),
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, box) {
                                final title = Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: nested ? 14 : 15.5,
                                    fontWeight: nested
                                        ? FontWeight.w400
                                        : FontWeight.w500,
                                    color: disabled
                                        ? color.onSurface.withValues(alpha: .45)
                                        : color.onSurface,
                                  ),
                                );
                                final description =
                                    showContext && item.contextLabel.isNotEmpty
                                    ? item.contextLabel
                                    : item.detail;
                                if (description.isEmpty) return title;
                                final summary = Text(
                                  description,
                                  maxLines: item.showFullDetail
                                      ? null
                                      : box.maxWidth < 420
                                      ? 2
                                      : 1,
                                  overflow: item.showFullDetail
                                      ? TextOverflow.visible
                                      : TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.3,
                                    color: color.onSurface.withValues(
                                      alpha: disabled ? .35 : .69,
                                    ),
                                  ),
                                );
                                final detail = disabled
                                    ? Row(
                                        children: [
                                          Flexible(child: summary),
                                          const SizedBox(width: 8),
                                          const Text(
                                            '已停用',
                                            style: TextStyle(
                                              fontSize: 14,
                                              height: 1.3,
                                              color: Color(0xFFC63732),
                                            ),
                                          ),
                                        ],
                                      )
                                    : summary;
                                if (box.maxWidth <
                                    MediaQuery.textScalerOf(
                                      context,
                                    ).scale(202)) {
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [title, detail],
                                  );
                                }
                                return Row(
                                  children: [
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: box.maxWidth * .57,
                                      ),
                                      child: title,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(child: detail),
                                  ],
                                );
                              },
                            ),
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
