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
    this.compact = false,
    this.busy = false,
    this.problem,
    this.actions,
    required this.children,
  });

  final String? title, subtitle, problem;
  final List<Widget> children;
  final Widget? actions;
  final bool busy, compact;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: MarketInputFocusScope(
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetAnimationDuration: Duration.zero,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 336 : 432),
          child: Stack(
            children: [
              SingleChildScrollView(
                padding: compact
                    ? const EdgeInsets.fromLTRB(20, 22, 20, 14)
                    : const EdgeInsets.fromLTRB(22, 30, 22, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (title != null)
                      Semantics(
                        header: true,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Text(
                            title!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              height: 1.32,
                            ),
                          ),
                        ),
                      ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          color: marketMuted,
                          fontSize: 15,
                          height: 1.5,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (title != null && children.isNotEmpty)
                      SizedBox(height: compact ? 14 : 24),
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
                      const SizedBox(height: 22),
                      actions!,
                    ],
                  ],
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: IconButton(
                  tooltip: '关闭',
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: Color(0xFF8D8E96),
                  ),
                  onPressed: busy ? null : () => Navigator.pop(context),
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
}) {
  Widget button(String label, VoidCallback? onTap, bool primary) =>
      FilledButton(
        onPressed: onTap,
        style: PiPressTheme.buttonStyle(
          FilledButton.styleFrom(
            backgroundColor: primary ? Colors.black : _paleBlue,
            foregroundColor: primary ? Colors.white : _blue,
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
            textStyle: const TextStyle(
              fontFamily: 'NotoSansCJKSC',
              fontSize: 16,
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
      final secondary = button(left, onLeft, false);
      final primary = button(right, onRight, true);
      if (bounds.maxWidth <
          MediaQuery.textScalerOf(context).scale(16) *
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
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 17),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(17),
          ),
          minimumSize: const Size(0, 122),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(dimension: 49, child: icon),
          const SizedBox(height: 11),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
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
    hintText: hint,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
    prefixIcon: const Icon(Icons.link_rounded, color: Color(0xFF9980FF)),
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

Widget _addMenu(BuildContext context, {required bool canCreate}) => _ToolDialog(
  title: '添加工具',
  compact: true,
  children: [
    for (final (idx, option) in _AddTool.values.indexed) ...[
      if (idx > 0) const Divider(height: 1, color: marketLine),
      ListTile(
        enabled: option != _AddTool.create || canCreate,
        subtitle: option == _AddTool.create && !canCreate
            ? const Text('请先在「我的 → 官方内置」中启用创建工具')
            : null,
        onTap: () => Navigator.pop(context, option),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        horizontalTitleGap: 10.5,
        minLeadingWidth: 31.5,
        leading: switch (option) {
          _AddTool.connect => marketIcon('mcp', size: 29.5),
          _AddTool.importTool => marketIcon(
            'upload-document',
            size: 29.5,
            color: marketInk,
          ),
          _AddTool.create => SvgPicture.string(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" '
            'fill="none" stroke="#191919" stroke-width="2.6" '
            'stroke-linecap="round" stroke-linejoin="round">'
            '<path d="M26.5 14h-3a5.5 5.5 0 1 0-10 0H7a3 3 0 0 0-3 3'
            'v6.5a5.5 5.5 0 1 1 0 10V40a3 3 0 0 0 3 3'
            'h6.5a5.5 5.5 0 1 1 10 0H30a3 3 0 0 0 3-3'
            'v-6.5a5.5 5.5 0 1 0 0-10V20.5"/>'
            '<path stroke-width="2.3" d="M39 1.8Q40 8 46.2 9Q40 10 39 16.2'
            'Q38 10 31.8 9Q38 8 39 1.8Z"/></svg>',
            width: 31.5,
            height: 31.5,
          ),
        },
        title: Text(switch (option) {
          _AddTool.connect => 'MCP连接器接入',
          _AddTool.importTool => '导入插件或技能',
          _AddTool.create => '让 π 帮我创建',
        }, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        trailing: const Icon(
          Icons.chevron_right_rounded,
          size: 22,
          color: marketMuted,
        ),
      ),
    ],
  ],
);
