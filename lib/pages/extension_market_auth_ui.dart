part of 'extension_market_page.dart';

const _authOutline = Color(0xFF554D73);

Widget _authIcon(
  String asset,
  double size,
  IconData fallback, {
  Color tint = _authOutline,
}) {
  Widget error(BuildContext _, Object _, StackTrace? _) =>
      Icon(fallback, size: size, color: _authOutline);
  if (asset.endsWith('.png')) {
    return Image.asset(asset, width: size, height: size, errorBuilder: error);
  }
  return SvgPicture.asset(
    asset,
    width: size,
    height: size,
    theme: SvgTheme(currentColor: tint),
    errorBuilder: error,
  );
}

class _AuthPanel extends StatelessWidget {
  const _AuthPanel({
    required this.title,
    required this.iconAsset,
    required this.busy,
    required this.onClose,
    this.subtitle,
    this.problem,
    this.primary,
    this.onPrimary,
    this.secondary,
    this.onSecondary,
    this.children = const [],
  });

  final String title;
  final String? iconAsset, subtitle, problem, primary, secondary;
  final bool busy;
  final VoidCallback onClose;
  final VoidCallback? onPrimary, onSecondary;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final phone = !isLearningTablet(context);
    return _ToolDialog(
      compact: phone,
      addMenu: true,
      title: title,
      leading: _authIcon(
        iconAsset ?? '${marketAssets}detail/add-mcp.svg',
        phone ? 24 : 44,
        Icons.hub_outlined,
      ),
      subtitle: subtitle,
      busy: busy,
      onClose: onClose,
      problem: problem,
      actions: primary == null
          ? null
          : _dialogActions(
              secondary ?? '',
              busy ? null : onSecondary,
              primary!,
              busy ? null : onPrimary,
              auth: true,
              compact: phone,
              busy: busy,
            ),
      children: children,
    );
  }
}

enum _AuthArt { browser, key, waiting, warning }

Widget _authArt(_AuthArt art, double size) => switch (art) {
  _AuthArt.browser || _AuthArt.waiting => _authIcon(
    '${marketAssets}detail/auth-browser.svg',
    size,
    Icons.web_asset_rounded,
    tint: art == _AuthArt.waiting
        ? const Color(0xFFDDD7FB)
        : const Color(0xFFD4E6FF),
  ),
  _AuthArt.key => _authIcon(
    '${marketAssets}detail/auth-key.svg',
    size,
    Icons.key_rounded,
  ),
  _AuthArt.warning => _authIcon(
    '${marketAssets}detail/auth-warning.svg',
    size,
    Icons.warning_amber_rounded,
  ),
};

class _AuthOption extends StatelessWidget {
  const _AuthOption({
    required this.art,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.link,
    this.onLink,
  });

  final _AuthArt art;
  final String title, subtitle;
  final String? link;
  final VoidCallback? onTap, onLink;

  @override
  Widget build(BuildContext context) {
    final phone = !isLearningTablet(context);
    return ListTile(
      onTap: onTap,
      minTileHeight: phone ? 64 : 92,
      minVerticalPadding: phone ? 8 : 12,
      contentPadding: EdgeInsets.zero,
      titleAlignment: ListTileTitleAlignment.center,
      horizontalTitleGap: phone ? 10 : 18,
      leading: _authArt(art, phone ? 28 : 50),
      title: Text(
        title,
        style: TextStyle(
          fontSize: phone ? LearningPhone.section : 18,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              color: marketMuted,
              fontSize: phone ? LearningPhone.label : 15,
              height: 1.45,
            ),
          ),
          if (link != null) _AuthLink(label: link!, onTap: onLink),
        ],
      ),
      trailing: onTap == null
          ? null
          : Icon(
              Icons.chevron_right,
              size: phone ? 18 : null,
              color: marketMuted,
            ),
    );
  }
}

class _AuthLink extends StatelessWidget {
  const _AuthLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      onPressed: onTap,
      style: PiPressTheme.buttonStyle(
        TextButton.styleFrom(
          foregroundColor: _blue,
          minimumSize: const Size(0, 48),
          padding: EdgeInsets.zero,
          textStyle: TextStyle(
            fontFamily: 'NotoSansCJKSC',
            fontSize: isLearningTablet(context) ? 15 : LearningPhone.label,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(label)),
          const SizedBox(width: 4),
          const Icon(Icons.north_east_rounded, size: 18),
        ],
      ),
    ),
  );
}

class _AuthInput extends StatefulWidget {
  const _AuthInput({
    required this.controller,
    required this.busy,
    required this.onChanged,
    this.token = false,
    this.error,
  });

  final TextEditingController controller;
  final bool busy, token;
  final ValueChanged<String> onChanged;
  final String? error;

  @override
  State<_AuthInput> createState() => _AuthInputState();
}

class _AuthInputState extends State<_AuthInput> {
  bool _revealed = false;

  @override
  void didUpdateWidget(_AuthInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.busy ||
        oldWidget.controller != widget.controller ||
        !widget.token) {
      _revealed = false;
    }
  }

  Future<void> _paste() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final controller = widget.controller;
    String? value;
    try {
      value = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    } on PlatformException {
      if (mounted) AppToast.show(context, '无法读取剪贴板，请长按输入框粘贴');
      return;
    }
    if (!mounted ||
        widget.busy ||
        widget.token ||
        controller != widget.controller ||
        controller.text.isNotEmpty) {
      return;
    }
    if (value == null || value.isEmpty) {
      AppToast.show(context, '剪贴板中没有链接');
      return;
    }
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    widget.onChanged(value);
  }

  Widget _suffix(bool phone) {
    if (widget.token) {
      return IconButton(
        tooltip: _revealed ? '隐藏令牌' : '显示令牌',
        onPressed: widget.busy
            ? null
            : () {
                FocusManager.instance.primaryFocus?.unfocus();
                setState(() => _revealed = !_revealed);
              },
        icon: Icon(
          _revealed ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          color: marketMuted,
        ),
      );
    }
    return ValueListenableBuilder(
      valueListenable: widget.controller,
      builder: (context, value, _) => value.text.isEmpty
          ? TextButton(
              onPressed: widget.busy ? null : _paste,
              style: PiPressTheme.buttonStyle(
                TextButton.styleFrom(
                  foregroundColor: _blue,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
              ),
              child: Text(
                '粘贴',
                style: phone
                    ? const TextStyle(fontSize: LearningPhone.label)
                    : null,
              ),
            )
          : IconButton(
              tooltip: '清除链接',
              onPressed: widget.busy
                  ? null
                  : () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      widget.controller.clear();
                      widget.onChanged('');
                    },
              icon: const Icon(
                Icons.cancel_rounded,
                size: 19,
                color: marketMuted,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = !isLearningTablet(context);
    return TextField(
      controller: widget.controller,
      onChanged: widget.onChanged,
      enabled: !widget.busy,
      obscureText: widget.token && !_revealed,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      keyboardType: widget.token
          ? TextInputType.visiblePassword
          : TextInputType.url,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        isDense: phone ? true : null,
        contentPadding: phone
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 10)
            : null,
        prefixIconConstraints: phone
            ? const BoxConstraints.tightFor(width: 36, height: 42)
            : null,
        hintText: widget.token ? '访问令牌' : 'https://example.com/mcp',
        hintStyle: TextStyle(
          fontSize: phone ? LearningPhone.caption : 16,
          color: marketMuted,
        ),
        errorText: widget.error,
        errorMaxLines: 5,
        prefixIcon: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: widget.token
              ? _authArt(_AuthArt.key, phone ? 21 : 28)
              : marketIcon('link', size: phone ? 18 : 24, color: _authOutline),
        ),
        suffixIcon: _suffix(phone),
      ),
    );
  }
}
