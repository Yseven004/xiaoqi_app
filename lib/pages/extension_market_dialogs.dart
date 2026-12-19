part of 'extension_market_page.dart';

const _blue = Color(0xFF1268F3);
const _paleBlue = Color(0xFFEAF3FF);
const _palePurple = Color(0xFFF1EDFF);

enum _AddTool { connect, importTool, create }

Future<T?> _marketDialog<T>(BuildContext context, WidgetBuilder builder) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showDialog<T>(
    context: context,
    requestFocus: false,
    barrierColor: const Color(0x550B1020),
    barrierDismissible: false,
    builder: (context) => Theme(
      data: PiPressTheme.data(marketTheme(context)),
      child: Builder(builder: builder),
    ),
  );
}

class _ToolDialog extends StatelessWidget {
  const _ToolDialog({
    this.title,
    this.subtitle,
    this.leading,
    this.onClose,
    this.addMenu = false,
    this.compact = false,
    this.busy = false,
    this.problem,
    this.actions,
    required this.children,
  });

  final String? title, subtitle, problem;
  final List<Widget> children;
  final Widget? leading, actions;
  final VoidCallback? onClose;
  final bool busy, addMenu, compact;

  Widget _heading(BuildContext context) {
    final compactIcon =
        leading != null && MediaQuery.sizeOf(context).width < 420;
    final heading = Text(
      title!,
      textAlign: compact || addMenu ? TextAlign.start : TextAlign.center,
      style: TextStyle(
        fontSize: compact
            ? LearningPhone.title
            : compactIcon
            ? 20
            : addMenu
            ? 25
            : 22,
        fontWeight: FontWeight.w700,
        height: 1.32,
      ),
    );
    if (leading == null) return heading;
    return Row(
      children: [
        leading!,
        SizedBox(width: compact || compactIcon ? 10 : 14),
        Expanded(child: heading),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy && onClose == null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !busy) onClose?.call();
    },
    child: MarketInputFocusScope(
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetAnimationDuration: Duration.zero,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(compact ? 18 : 25),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: compact
                ? 300
                : addMenu
                ? 488
                : 432,
          ),
          child: Stack(
            children: [
              SingleChildScrollView(
                padding: compact
                    ? EdgeInsets.fromLTRB(
                        18,
                        18,
                        18,
                        actions == null && subtitle == null ? 12 : 16,
                      )
                    : addMenu
                    ? EdgeInsets.fromLTRB(
                        MediaQuery.sizeOf(context).width < 500 ? 18 : 32,
                        28,
                        MediaQuery.sizeOf(context).width < 500 ? 18 : 32,
                        22,
                      )
                    : const EdgeInsets.fromLTRB(22, 30, 22, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (title != null)
                      Semantics(
                        header: true,
                        child: Padding(
                          padding: compact
                              ? const EdgeInsets.only(right: 26)
                              : addMenu
                              ? const EdgeInsets.only(right: 48)
                              : const EdgeInsets.symmetric(horizontal: 22),
                          child: _heading(context),
                        ),
                      ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          color: marketMuted,
                          fontSize: compact ? LearningPhone.label : 15,
                          height: 1.5,
                        ),
                        textAlign: !compact && leading == null
                            ? TextAlign.center
                            : TextAlign.start,
                      ),
                    ],
                    if (title != null && children.isNotEmpty)
                      SizedBox(
                        height: compact ? (subtitle == null ? 10 : 14) : 24,
                      ),
                    ...children,
                    if (problem != null) ...[
                      const SizedBox(height: 14),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          problem!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFFB3261E),
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                    if (actions != null) ...[
                      SizedBox(height: compact ? 12 : 22),
                      actions!,
                    ],
                  ],
                ),
              ),
              Positioned(
                top: compact
                    ? 6
                    : addMenu
                    ? 20
                    : 2,
                right: compact
                    ? 4
                    : addMenu
                    ? 18
                    : 2,
                child: IconButton(
                  tooltip: '关闭',
                  icon: Icon(
                    Icons.close_rounded,
                    size: compact ? 18 : 20,
                    color: Color(0xFF8D8E96),
                  ),
                  onPressed: busy
                      ? null
                      : onClose ?? () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _dialogActions(
  String left,
  VoidCallback? onLeft,
  String right,
  VoidCallback? onRight, {
  bool busy = false,
  bool auth = false,
  bool compact = false,
}) {
  Widget button(String label, VoidCallback? onTap, bool primary) =>
      FilledButton(
        onPressed: onTap,
        style: PiPressTheme.buttonStyle(
          FilledButton.styleFrom(
            backgroundColor: primary
                ? Colors.black
                : auth
                ? const Color(0xFFDAE9FF)
                : _paleBlue,
            foregroundColor: primary
                ? Colors.white
                : auth
                ? marketInk
                : _blue,
            minimumSize: Size(0, compact ? 36 : 48),
            padding: EdgeInsets.symmetric(
              horizontal: 8,
              vertical: compact ? 7 : 12,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(compact ? 9 : 15),
            ),
            textStyle: TextStyle(
              fontFamily: 'NotoSansCJKSC',
              fontSize: compact ? LearningPhone.body : 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        child: busy && primary
            ? Semantics(liveRegion: true, child: Text(label))
            : Text(label, textAlign: TextAlign.center),
      );
  return LayoutBuilder(
    builder: (context, bounds) {
      final primary = button(right, onRight, true);
      if (auth && left.isEmpty) return primary;
      final secondary = button(left, onLeft, false);
      if (bounds.maxWidth <
          MediaQuery.textScalerOf(
                    context,
                  ).scale(compact ? LearningPhone.body : 16) *
                  (left.length + right.length + 2) +
              36) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [secondary, const SizedBox(height: 8), primary],
        );
      }
      return Row(
        children: [
          Expanded(flex: math.max(6, left.length), child: secondary),
          const SizedBox(width: 10),
          Expanded(flex: math.max(6, right.length), child: primary),
        ],
      );
    },
  );
}

Widget _sourceChoices({
  required bool compact,
  required Widget firstIcon,
  required String first,
  required VoidCallback? onFirst,
  required String second,
  required VoidCallback? onSecond,
}) {
  Widget option(
    String label,
    Widget icon,
    Color background,
    VoidCallback? action,
  ) => Expanded(
    child: TextButton(
      onPressed: action,
      style: PiPressTheme.buttonStyle(
        TextButton.styleFrom(
          backgroundColor: background,
          foregroundColor: marketInk,
          padding: EdgeInsets.symmetric(
            horizontal: 5,
            vertical: compact ? 10 : 17,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(compact ? 12 : 17),
          ),
          minimumSize: Size(0, compact ? 84 : 122),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: compact ? 32 : 49,
            child: compact ? FittedBox(child: icon) : icon,
          ),
          SizedBox(height: compact ? 6 : 11),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? LearningPhone.body : 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );
  return IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        option(first, firstIcon, _paleBlue, onFirst),
        const SizedBox(width: 12),
        option(
          second,
          Transform.rotate(
            angle: -.8,
            child: const Icon(
              Icons.link_rounded,
              size: 48,
              color: Color(0xFF9980FF),
            ),
          ),
          _palePurple,
          onSecond,
        ),
      ],
    ),
  );
}

Widget _linkInput(
  TextEditingController controller, {
  required bool compact,
  required String hint,
  required String label,
  required VoidCallback onClear,
  required ValueChanged<String> onChanged,
  bool enabled = true,
}) => TextField(
  controller: controller,
  enabled: enabled,
  keyboardType: TextInputType.url,
  onChanged: onChanged,
  autocorrect: false,
  enableSuggestions: false,
  decoration: InputDecoration(
    labelText: label,
    isDense: compact ? true : null,
    contentPadding: compact ? const EdgeInsets.all(10) : null,
    prefixIconConstraints: compact
        ? const BoxConstraints.tightFor(width: 36, height: 42)
        : null,
    hintText: hint,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
    prefixIcon: Icon(
      Icons.link_rounded,
      size: compact ? 19 : null,
      color: const Color(0xFF9980FF),
    ),
    suffixIcon: controller.text.isEmpty
        ? null
        : IconButton(
            tooltip: '清除链接',
            onPressed: enabled ? onClear : null,
            icon: const Icon(
              Icons.cancel_rounded,
              size: 18,
              color: Color(0xFFB4B4BA),
            ),
          ),
  ),
);

Widget _addMenu(
  BuildContext context, {
  required bool canCreate,
  required bool showCreate,
}) {
  // Match the shared composer-create.svg outline across all three actions.
  const outline = Color(0xFF554D73);
  final phone = !isLearningTablet(context);
  final iconSize = phone ? 26.0 : 44.0;
  return _ToolDialog(
    title: '添加工具',
    addMenu: true,
    compact: phone,
    children: [
      for (final option in _AddTool.values)
        if (showCreate || option != _AddTool.create)
          ListTile(
            enabled: option != _AddTool.create || canCreate,
            subtitle: option == _AddTool.create && !canCreate
                ? const Text('请先在「我的 → 官方内置」中启用创建工具')
                : null,
            onTap: () => Navigator.pop(context, option),
            contentPadding: EdgeInsets.zero,
            minTileHeight: phone ? 54 : 92,
            horizontalTitleGap: phone ? 12 : 24,
            minLeadingWidth: iconSize,
            leading: SvgPicture.asset(
              switch (option) {
                _AddTool.connect =>
                  'assets/icons/extension_market/detail/add-mcp.svg',
                _AddTool.importTool =>
                  'assets/icons/extension_market/detail/import-tool.svg',
                _AddTool.create => 'assets/icons/composer-create.svg',
              },
              theme: const SvgTheme(currentColor: outline),
              width: iconSize,
              height: iconSize,
              errorBuilder: (_, _, _) => Icon(
                switch (option) {
                  _AddTool.connect => Icons.hub_outlined,
                  _AddTool.importTool => Icons.upload_file_rounded,
                  _AddTool.create => Icons.extension_outlined,
                },
                color: outline,
                size: iconSize,
              ),
            ),
            title: Text(
              switch (option) {
                _AddTool.connect => '接入 MCP 连接器',
                _AddTool.importTool => '导入插件或技能',
                _AddTool.create => '让 π 帮我创建',
              },
              style: TextStyle(
                fontSize: phone ? LearningPhone.section : 18,
                fontWeight: phone ? FontWeight.w500 : FontWeight.w600,
              ),
            ),
            trailing: Icon(
              Icons.chevron_right,
              size: phone ? 18 : 22,
              color: marketMuted,
            ),
          ),
    ],
  );
}
