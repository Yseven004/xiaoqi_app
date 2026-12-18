part of 'reading_companion_composer.dart';

const _fileImage = 'assets/images/home_attachment_image.svg';
const _line = Color(0xFFEBEBEB);

extension _CompanionMenus on _ReadingCompanionComposerState {
  Widget _buildMenu(_CompanionMenu menu, {required bool compactReasoning}) {
    return switch (menu) {
      _CompanionMenu.root => _menuSurface(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
          child: Column(
            children: [
              _menuRow(
                '文件',
                const Icon(PhosphorIconsRegular.paperclip, size: 19),
                () => _showMenu(_CompanionMenu.files),
              ),
              _menuRow(
                '工具',
                const Icon(PhosphorIconsRegular.squaresFour, size: 19),
                () {
                  _controls.currentState?.showTools();
                },
              ),
              _menuRow(
                '资料',
                const Icon(PhosphorIconsRegular.folder, size: 19),
                () {
                  _controls.currentState?.showSources();
                },
              ),
            ],
          ),
        ),
      ),
      _CompanionMenu.files => _filesMenu(),
      _CompanionMenu.imageSource => _imageSourceMenu(),
      _CompanionMenu.reasoning => HomeChatReasoningMenu(
        compact: compactReasoning,
        selection: widget.reasoningSelection,
        onChanged: widget.onReasoningChanged,
      ),
    };
  }

  Widget _filesMenu() => _subMenu(
    '文件',
    children: [
      _menuRow(
        '图片',
        const _CompanionIcon(_fileImage),
        () => _showMenu(_CompanionMenu.imageSource),
        subtitle: '从相册选择或拍照',
      ),
      const Divider(height: 1, color: _line),
      _menuRow(
        '本地文件',
        const _CompanionIcon('assets/images/home_attachment_file.svg'),
        () => _pickAttachment(2),
        subtitle: '浏览设备文件',
      ),
      const Divider(height: 1, color: _line),
      _menuRow(
        '微信文件',
        const _CompanionIcon('assets/images/home_attachment_wechat.svg'),
        () => _pickAttachment(3),
        subtitle: '从微信添加附件',
      ),
    ],
  );

  Widget _imageSourceMenu() => _subMenu(
    '图片',
    onClose: () => _showMenu(_CompanionMenu.files),
    children: [
      _menuRow(
        '从相册选择',
        const _CompanionIcon(_fileImage),
        () => _pickAttachment(0),
      ),
      const Divider(height: 1, color: _line),
      _menuRow(
        '拍照',
        const _CompanionIcon('assets/images/home_attachment_camera.svg'),
        () {
          _pickAttachment(1);
        },
      ),
    ],
  );

  void _pickAttachment(int action) =>
      _activate(() => widget.onAddAttachment(action));

  Widget _menuSurface({required Widget child}) => Material(
    color: Theme.of(context).colorScheme.surface,
    elevation: 5,
    surfaceTintColor: Colors.transparent,
    shadowColor: const Color(0x24000000),
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: Color(0xFFD8D8D8)),
      borderRadius: BorderRadius.circular(14),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget _subMenu(
    String title, {
    required List<Widget> children,
    Widget? pinnedTop,
    Widget? pinnedBottom,
    VoidCallback? onClose,
  }) => _menuSurface(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final header = Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: '关闭$title菜单',
              onPressed: onClose ?? () => _showMenu(null),
              icon: const _CompanionIcon(
                'assets/icons/note_format/close.svg',
                size: 14,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            ),
          ],
        );
        const panelInsets = EdgeInsets.fromLTRB(16, 5, 13, 9);
        final list = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
        final textScale = MediaQuery.textScalerOf(context).scale(17) / 17;
        final pinnedMinHeight =
            58.0 +
            (pinnedTop == null ? 0 : 58 * textScale) +
            (pinnedBottom == null ? 0 : 48 * textScale);
        if (constraints.maxHeight < pinnedMinHeight) {
          // Keep everything reachable when the IME or split screen leaves
          // less than a full header and tool row.
          return SingleChildScrollView(
            primary: false,
            padding: panelInsets,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [header, ?pinnedTop, list, ?pinnedBottom],
            ),
          );
        }
        return Padding(
          padding: panelInsets,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              ?pinnedTop,
              Flexible(
                child: SingleChildScrollView(primary: false, child: list),
              ),
              ?pinnedBottom,
            ],
          ),
        );
      },
    ),
  );

  Widget _menuRow(
    String title,
    Widget leading,
    VoidCallback onTap, {
    String? subtitle,
  }) => InkWell(
    borderRadius: BorderRadius.circular(7),
    onTap: onTap,
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: subtitle == null ? 44 : 50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
        child: Row(
          children: [
            SizedBox.square(dimension: 20, child: Center(child: leading)),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 15,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
