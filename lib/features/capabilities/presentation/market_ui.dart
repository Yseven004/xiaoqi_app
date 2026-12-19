import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../widgets/learning_controls.dart';
import '../../../widgets/pi_page.dart';
import '../../../widgets/pi_press_theme.dart';

const marketInk = Color(0xFF191919);
const marketMuted = Color(0xFF6B6B6B);
const marketLine = Color(0xFFE8E8E8);
const marketSoft = Color(0xFFF4F4F4);
const marketBarrier = Color(0x44000000);
const marketSuccess = Color(0xFF247344);
const marketCreationMuted = Color(0xFF68728C);
const marketAssets = 'assets/icons/extension_market/';
const marketOfficialDeveloper = '第七世界';

/// Applies the market form focus policy to touch, mouse and keyboard dismissal.
class MarketInputFocusScope extends StatefulWidget {
  const MarketInputFocusScope({required this.child, super.key});

  final Widget child;

  @override
  State<MarketInputFocusScope> createState() => _MarketInputFocusScopeState();
}

class _MarketInputFocusScopeState extends State<MarketInputFocusScope>
    with WidgetsBindingObserver {
  bool _keyboardVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardVisible = View.of(context).viewInsets.bottom > 0;
  }

  @override
  void didChangeMetrics() {
    final visible = View.of(context).viewInsets.bottom > 0;
    final dismissed = _keyboardVisible && !visible;
    _keyboardVisible = visible;
    if (!dismissed) return;
    final focus = FocusManager.instance.primaryFocus;
    final editable = focus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (editable == null || editable.widget.controller.text.isNotEmpty) return;
    if (editable.context
            .findAncestorStateOfType<_MarketInputFocusScopeState>() !=
        this) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          focus == FocusManager.instance.primaryFocus &&
          editable.mounted &&
          editable.widget.controller.text.isEmpty) {
        focus?.unfocus();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      EditableTextTapOutsideIntent:
          CallbackAction<EditableTextTapOutsideIntent>(
            onInvoke: (intent) {
              intent.focusNode.unfocus();
              return null;
            },
          ),
    },
    child: widget.child,
  );
}

Widget marketIcon(String name, {double size = 22, Color? color}) =>
    SvgPicture.asset(
      name == 'mcp'
          ? 'assets/icons/capabilities/mcp_connector.svg'
          : '${marketAssets}detail/$name.svg',
      width: size,
      height: size,
      colorFilter: color == null
          ? null
          : ColorFilter.mode(color, BlendMode.srcIn),
    );

/// The sliver, preview limits and rows must agree on the same column count.
enum MarketCatalogLayout {
  tablet,
  phone;

  static bool usesTwoColumns(BuildContext context, double width) =>
      isLearningTablet(context) &&
      MarketGrid.usesTwoColumns(
        context,
        width,
        MarketGrid.defaultMinTwoColumnWidth,
      );

  static MarketCatalogLayout resolve(BuildContext context) =>
      isLearningTablet(context) ? tablet : phone;

  static MarketCatalogLayout of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CatalogScope>()?.layout ??
      tablet;

  double get titleSize => this == tablet ? 15 : LearningPhone.body;
  double get caption => this == tablet ? 13 : LearningPhone.caption;
  double get rowHeight => this == tablet ? 71 : LearningPhone.rowHeight;
  double get iconSize => this == tablet ? 40 : LearningPhone.icon;
  double get iconGap => this == tablet ? 12 : LearningPhone.iconGap;
}

class _CatalogScope extends InheritedWidget {
  const _CatalogScope(this.layout, {required super.child});
  final MarketCatalogLayout layout;

  @override
  bool updateShouldNotify(_CatalogScope oldWidget) =>
      layout != oldWidget.layout;
}

class MarketCatalogGrid extends StatelessWidget {
  const MarketCatalogGrid({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final pair = MarketCatalogLayout.usesTwoColumns(
        context,
        constraints.maxWidth,
      );
      final layout = MarketCatalogLayout.resolve(context);
      return _CatalogScope(
        layout,
        child: pair
            ? Table(
                columnWidths: const {1: FixedColumnWidth(18)},
                defaultVerticalAlignment:
                    TableCellVerticalAlignment.intrinsicHeight,
                children: [
                  for (var index = 0; index < children.length; index += 2)
                    TableRow(
                      children: [
                        children[index],
                        const SizedBox.shrink(),
                        index + 1 < children.length
                            ? children[index + 1]
                            : const SizedBox.shrink(),
                      ],
                    ),
                ],
              )
            : Column(children: children),
      );
    },
  );
}

const marketDisabledLabel = Text(
  '停用',
  style: TextStyle(
    color: piPageRed,
    fontWeight: FontWeight.w500,
    fontSize: 12.5,
  ),
);

Widget marketToolName(String name, TextStyle style, {required bool disabled}) {
  final title = Text(
    name,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: style,
  );
  if (!disabled) return title;
  return Row(
    children: [
      Flexible(child: title),
      const SizedBox(width: 7),
      marketDisabledLabel,
    ],
  );
}

class MarketCatalogRow extends StatelessWidget {
  const MarketCatalogRow({
    required this.name,
    required this.description,
    required this.icon,
    required this.action,
    this.onTap,
    this.onLongPress,
    this.actionFeedback,
    this.footer,
    this.disabled = false,
    super.key,
  });

  static const divider = Border(bottom: BorderSide(color: Color(0xFFF0F0F0)));

  final String name, description;
  final bool disabled;
  final Widget icon, action;
  final Widget? actionFeedback, footer;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final layout = MarketCatalogLayout.of(context);
      final content = Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            SizedBox.square(dimension: layout.iconSize, child: icon),
            SizedBox(width: layout.iconGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  marketToolName(
                    name,
                    TextStyle(
                      fontSize: layout.titleSize,
                      fontWeight: FontWeight.w600,
                    ),
                    disabled: disabled,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    description,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: layout.caption,
                      height: 1.3,
                      color: marketMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
      return Container(
        decoration: const BoxDecoration(border: divider),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: layout.rowHeight),
              child: Row(
                children: [
                  Expanded(
                    child: onTap == null && onLongPress == null
                        ? content
                        : InkWell(
                            onTap: onTap,
                            onLongPress: onLongPress,
                            child: content,
                          ),
                  ),
                  const SizedBox(width: 8),
                  if (actionFeedback == null)
                    action
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: (constraints.maxWidth * .45).clamp(
                          0.0,
                          172.0,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [action, actionFeedback!],
                      ),
                    ),
                ],
              ),
            ),
            if (footer != null)
              Padding(
                padding: EdgeInsets.only(
                  left: layout.iconSize + layout.iconGap,
                  bottom: 10,
                ),
                child: footer!,
              ),
          ],
        ),
      );
    },
  );
}

Widget marketRowButton(
  String label,
  VoidCallback? onPressed, {
  bool busy = false,
}) => Builder(
  builder: (context) => OutlinedButton(
    style: PiPressTheme.localStyle(
      context,
      OutlinedButton.styleFrom(
        foregroundColor: marketInk,
        minimumSize: isLearningTablet(context)
            ? const Size(58, 36)
            : const Size(52, LearningPhone.actionHeight),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        side: const BorderSide(color: Color(0xFF8E8E8E)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            isLearningTablet(context) ? 10 : LearningPhone.actionRadius,
          ),
        ),
      ),
    ),
    onPressed: onPressed,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy) ...[
          const SizedBox.square(
            dimension: 13,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              valueColor: AlwaysStoppedAnimation<Color>(marketMuted),
            ),
          ),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: isLearningTablet(context) ? 13 : LearningPhone.caption,
            ),
          ),
        ),
      ],
    ),
  ),
);

class MarketRowSwitch extends StatelessWidget {
  const MarketRowSwitch({
    required this.name,
    required this.value,
    required this.onChanged,
    this.menuOnly = false,
    super.key,
  }) : _locked = false;

  const MarketRowSwitch.alwaysOn({required this.name, super.key})
    : value = true,
      onChanged = null,
      menuOnly = false,
      _locked = true;

  const MarketRowSwitch.disabled({required this.name, super.key})
    : value = false,
      onChanged = null,
      menuOnly = false,
      _locked = true;

  final String name;
  final bool value, _locked, menuOnly;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final layout = MarketCatalogLayout.of(context);
    final scaled = Transform.scale(
      scale: switch (layout) {
        MarketCatalogLayout.tablet => .77,
        MarketCatalogLayout.phone => .65,
      },
      alignment: Alignment.centerRight,
      transformHitTests: false,
      child: Switch(
        value: value,
        onChanged: onChanged,
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStatePropertyAll(
          _locked && value
              ? const Color(0xFF839BC0)
              : value
              ? const Color(0xFF217AFF)
              : const Color(0xFFD4D8DE),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
    // Reduce the painted track, retain a separate 48 dp hit area.
    final toggle = layout == MarketCatalogLayout.tablet
        ? scaled
        : SizedBox.square(
            dimension: 48,
            child: OverflowBox(
              alignment: Alignment.centerRight,
              minWidth: 60,
              maxWidth: 60,
              child: scaled,
            ),
          );
    return _locked
        ? Semantics(
            label: value ? '$name，已开启，不可关闭' : '$name，已停用',
            enabled: false,
            toggled: value,
            excludeSemantics: true,
            child: toggle,
          )
        : Semantics(
            label: menuOnly ? '在工具弹窗显示$name' : '启用$name',
            child: toggle,
          );
  }
}

Widget marketIconButton(
  String icon,
  String label,
  VoidCallback? onPressed, {
  bool edgeAligned = false,
}) => IconButton(
  tooltip: label,
  onPressed: onPressed,
  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
  padding: edgeAligned ? EdgeInsets.zero : null,
  alignment: edgeAligned ? Alignment.centerLeft : Alignment.center,
  icon: marketIcon(icon),
);

Widget marketButton(
  String label,
  VoidCallback? onPressed, {
  String? icon,
  bool primary = false,
  bool selected = false,
  bool outlined = true,
  double radius = 99,
  double height = 48,
  double fontSize = 15,
  Color? primaryColor,
  Color? primaryForegroundColor,
  String? fontFamily,
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
    horizontal: 18,
    vertical: 10,
  ),
}) => Builder(
  builder: (context) => TextButton(
    onPressed: onPressed,
    style: PiPressTheme.localStyle(
      context,
      TextButton.styleFrom(
        minimumSize: Size(0, height),
        padding: padding,
        foregroundColor: primary
            ? primaryForegroundColor ?? Colors.white
            : marketInk,
        disabledForegroundColor: primary
            ? primaryForegroundColor ?? Colors.white
            : marketMuted,
        disabledBackgroundColor: primary ? const Color(0xFFA3A3A3) : null,
        backgroundColor: primary
            ? primaryColor ?? const Color(0xFF1D1D1D)
            : selected
            ? const Color(0xFFF0F0F0)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: primary || selected || !outlined
              ? BorderSide.none
              : const BorderSide(color: Color(0xFFDEDEDE)),
        ),
        textStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: fontSize,
          fontWeight: FontWeight.w400,
        ),
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          marketIcon(icon, size: 20, color: primary ? Colors.white : null),
          const SizedBox(width: 8),
        ],
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ],
    ),
  ),
);

Widget marketDialogButton(
  String label,
  VoidCallback? onPressed, {
  String? icon,
  bool primary = false,
  bool selected = false,
  bool outlined = true,
  double height = 48,
  double fontSize = 15,
  Color? primaryColor,
  Color? primaryForegroundColor,
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
    horizontal: 18,
    vertical: 10,
  ),
}) => marketButton(
  label,
  onPressed,
  icon: icon,
  primary: primary,
  selected: selected,
  outlined: outlined,
  radius: 8,
  height: height,
  fontSize: fontSize,
  primaryColor: primaryColor,
  primaryForegroundColor: primaryForegroundColor,
  fontFamily: 'NotoSansCJKSC',
  padding: padding,
);

double marketSegmentScale(BuildContext context) =>
    (MediaQuery.textScalerOf(context).scale(17) / 17)
        .clamp(1.0, double.infinity)
        .toDouble();

Widget marketSegmentedSwitch(
  BuildContext context, {
  required List<String> labels,
  required int selectedIndex,
  required ValueChanged<int>? onSelected,
  required double width,
  double height = 48,
  double fontSize = 17,
  bool expandTapTarget = false,
}) {
  final scale = marketSegmentScale(context);
  // The market artwork defines these proportions at 48 dp high. Keep the
  // corners and inset proportional to height when the dialog is wider.
  final proportions = height * scale / 48;
  final outerRadius = BorderRadius.circular(13 * proportions);
  final innerRadius = BorderRadius.circular(10 * proportions);
  final buttons = Row(
    children: [
      for (var index = 0; index < labels.length; index++)
        Expanded(
          child: Semantics(
            selected: selectedIndex == index,
            child: TextButton(
              onPressed: onSelected == null ? null : () => onSelected(index),
              style:
                  TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: selectedIndex == index
                        ? marketInk
                        : marketMuted,
                    shape: RoundedRectangleBorder(borderRadius: innerRadius),
                    textStyle: TextStyle(
                      fontSize: fontSize,
                      fontFamilyFallback: const ['NotoSansCJKSC'],
                      fontWeight: selectedIndex == index
                          ? FontWeight.w500
                          : FontWeight.w400,
                    ),
                    animationDuration: Duration.zero,
                    splashFactory: NoSplash.splashFactory,
                  ).copyWith(
                    overlayColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.pressed)
                          ? Colors.transparent
                          : null,
                    ),
                  ),
              child: Center(child: Text(labels[index])),
            ),
          ),
        ),
    ],
  );
  final track = SizedBox(
    width: width * scale,
    height: height * scale,
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: outerRadius,
        border: Border.all(color: const Color(0xFFE7E7E7)),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xD9ECECEC), Color(0xA6E7E7E7)],
        ),
      ),
      child: ClipRRect(
        borderRadius: outerRadius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Align(
              alignment: selectedIndex == 0
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: .5,
                heightFactor: 1,
                child: Padding(
                  padding: EdgeInsets.all(4 * proportions),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: innerRadius,
                      border: Border.all(
                        color: const Color(0xFFE5E5E5),
                        width: .6,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0x12000000),
                          offset: Offset(0, 1.5 * proportions),
                          blurRadius: 2 * proportions,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (!expandTapTarget) buttons,
          ],
        ),
      ),
    ),
  );
  if (!expandTapTarget) return track;
  return SizedBox(
    width: width * scale,
    height: (height * scale).clamp(48.0, double.infinity),
    child: Stack(
      alignment: Alignment.center,
      children: [
        track,
        Positioned.fill(child: buttons),
      ],
    ),
  );
}

List<String> marketUploadExtensions({
  required bool skill,
  required Map<String, dynamic>? policy,
}) => (policy?['upload_extensions'] as List? ?? [])
    .map((e) => e.toString().toLowerCase().replaceFirst(RegExp(r'^\.'), ''))
    .where((extension) => extension.isNotEmpty && (skill || extension != 'md'))
    .toSet()
    .toList();

List<String> marketAndroidPickerExtensions({
  required bool skill,
  required Map<String, dynamic>? policy,
}) {
  final extensions = marketUploadExtensions(skill: skill, policy: policy);
  final pickerExtensions = <String>{};
  for (final extension in extensions) {
    pickerExtensions.addAll(switch (extension) {
      'zip' => ['zip'],
      // Android resolves extensions to MIME types; compound suffixes are unknown.
      'tar.gz' || 'tgz' => ['gz', 'tgz'],
      'skill' => ['skill', 'zip'],
      'md' => ['md', 'markdown'],
      _ => <String>[],
    });
  }
  return pickerExtensions.toList();
}

String? validateMarketUpload({
  required String name,
  required int size,
  required bool skill,
  required Map<String, dynamic>? policy,
}) {
  final allowed = marketUploadExtensions(skill: skill, policy: policy);
  final limit = (policy?['max_archive_bytes'] as num?)?.toInt();
  if (limit == null) return '无法取得上传限制，请稍后重试。';
  if (!allowed.any((extension) => name.toLowerCase().endsWith('.$extension'))) {
    return '不支持此文件格式，请上传${skill ? 'SKILL.md 或技能压缩包' : '插件压缩包'}。支持：${allowed.join('、')}。';
  }
  if (size <= 0) return '文件为空，请重新上传。';
  if (size > limit) {
    return '文件大小为 ${formatMarketFileSize(size)}，超过 ${formatMarketFileSize(limit)} 上限。';
  }
  return null;
}

String formatMarketFileSize(int bytes) {
  String compact(double value) =>
      value.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    final value = bytes / 1024;
    return '${compact(value)} KB';
  }
  final value = bytes / (1024 * 1024);
  return '${compact(value)} MB';
}

String? validateMcpServerUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return '请输入有效的 HTTPS 服务器地址，凭据填写在私有令牌栏。';
  }
  return null;
}

ThemeData marketTheme(BuildContext context) => Theme.of(context).copyWith(
  scaffoldBackgroundColor: Colors.white,
  colorScheme:
      ColorScheme.fromSeed(
        seedColor: marketInk,
        brightness: Brightness.light,
        dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
      ).copyWith(
        primary: marketInk,
        surface: Colors.white,
        error: const Color(0xFFA52B25),
      ),
  textTheme: Theme.of(
    context,
  ).textTheme.apply(bodyColor: marketInk, displayColor: marketInk),
  popupMenuTheme: Theme.of(context).popupMenuTheme.copyWith(
    position: PopupMenuPosition.under,
    color: Colors.white,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: false,
    contentPadding: const EdgeInsets.all(14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: marketLine),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFFDEDEDE)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFF888888), width: 2),
    ),
  ),
);

Widget marketLink(
  String label,
  VoidCallback? onPressed, {
  String icon = 'link',
}) => Align(
  alignment: Alignment.centerLeft,
  child: TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: marketMuted,
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(vertical: 10),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w400),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        marketIcon(icon, size: 20, color: marketMuted),
        const SizedBox(width: 8),
        Flexible(child: Text(label)),
        const SizedBox(width: 8),
        marketIcon('caret-right', size: 16, color: marketMuted),
      ],
    ),
  ),
);

class MarketBrand extends StatelessWidget {
  const MarketBrand(
    this.asset, {
    this.size = 40,
    this.glyphSize = 25,
    this.soft = false,
    super.key,
  });
  final String asset;
  final double size, glyphSize;
  final bool soft;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: soft ? marketSoft : Colors.white,
      border: soft ? null : Border.all(color: const Color(0xFFE6E6E6)),
      borderRadius: BorderRadius.circular(
        size >= 70
            ? 18
            : size >= 60
            ? 15
            : 9,
      ),
    ),
    alignment: Alignment.center,
    child: SvgPicture.asset(asset, width: glyphSize, height: glyphSize),
  );
}

class MarketFrame extends StatelessWidget {
  const MarketFrame({required this.children, this.footer, super.key});
  final List<Widget> children;
  final Widget? footer;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final inset = constraints.maxWidth <= 600 ? 20.0 : 32.0;
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        inset,
                        14,
                        inset,
                        footer == null ? 76 : 24,
                      ),
                      children: children,
                    ),
                  ),
                  if (footer != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(inset, 16, inset, 20),
                      child: footer!,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

Widget marketHeading(String title, {String? subtitle}) => Padding(
  padding: const EdgeInsets.only(top: 30, bottom: 24),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w600,
          height: 1.32,
          letterSpacing: -.6,
        ),
      ),
      if (subtitle != null) ...[
        const SizedBox(height: 10),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 17,
            color: marketMuted,
            height: 1.55,
          ),
        ),
      ],
    ],
  ),
);

Widget marketSection(String title, {VoidCallback? onTap, String? count}) =>
    Padding(
      padding: const EdgeInsets.only(top: 30, bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 6),
                Text(
                  count,
                  style: const TextStyle(fontSize: 20, color: marketMuted),
                ),
              ],
              if (onTap != null) ...[
                const SizedBox(width: 7),
                marketIcon('caret-right', size: 16),
              ],
            ],
          ),
        ),
      ),
    );

class MarketGrid extends StatelessWidget {
  const MarketGrid({
    required this.children,
    this.minTwoColumnWidth = defaultMinTwoColumnWidth,
    this.gap = 36,
    super.key,
  });
  static const defaultMinTwoColumnWidth = 541.0;
  final List<Widget> children;
  final double minTwoColumnWidth, gap;

  static bool usesTwoColumns(
    BuildContext context,
    double width,
    double minWidth,
  ) => width >= minWidth && MediaQuery.textScalerOf(context).scale(17) <= 24;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      final columns =
          usesTwoColumns(context, constraints.maxWidth, minTwoColumnWidth)
          ? 2
          : 1;
      final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
      return SizedBox(
        width: constraints.maxWidth,
        child: Wrap(
          spacing: gap,
          children: children
              .map((child) => SizedBox(width: width, child: child))
              .toList(),
        ),
      );
    },
  );
}

class MarketList extends StatelessWidget {
  const MarketList({required this.children, super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var index = 0; index < children.length; index++) ...[
        if (index > 0)
          const Divider(
            height: 1,
            thickness: 1,
            indent: 54,
            color: Color(0xFFF0F0F0),
          ),
        children[index],
      ],
    ],
  );
}

Widget marketEmpty(
  String title,
  String message, {
  String? action,
  VoidCallback? onAction,
}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 38),
  child: Column(
    children: [
      marketIcon('search', size: 34),
      const SizedBox(height: 16),
      Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 9),
      Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(color: marketMuted, height: 1.65),
      ),
      if (action != null) ...[
        const SizedBox(height: 20),
        marketButton(action, onAction),
      ],
    ],
  ),
);

Widget marketEmptyState({
  required String title,
  required String message,
  Widget? leading,
  bool compact = false,
  EdgeInsetsGeometry padding = const EdgeInsets.only(top: 84, bottom: 24),
}) => Padding(
  padding: padding,
  child: Column(
    children: [
      if (leading != null) ...[leading, const SizedBox(height: 18)],
      Text(
        title,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: compact ? LearningPhone.section : 17,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 8),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: compact ? LearningPhone.label : 14,
            color: marketMuted,
            height: compact ? 1.5 : 1.65,
          ),
        ),
      ),
    ],
  ),
);

Widget marketError(String message, VoidCallback retry) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 12),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        message,
        style: const TextStyle(color: Color(0xFFA52B25), height: 1.6),
      ),
      marketButton('重试', retry),
    ],
  ),
);

Widget marketSkeleton() => Semantics(
  label: '正在加载扩展',
  liveRegion: true,
  child: MarketGrid(
    children: List.generate(
      6,
      (_) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: marketSoft,
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(height: 14, width: 120, color: marketSoft),
                  const SizedBox(height: 10),
                  Container(height: 10, color: marketSoft),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

class MarketDialog extends StatefulWidget {
  const MarketDialog({
    required this.title,
    required this.children,
    this.actions = const [],
    this.canClose = true,
    this.onClose,
    this.leadingAction,
    this.moveWithKeyboard = false,
    this.maxWidth = 520,
    this.cornerRadius = 25,
    this.contentPadding = const EdgeInsets.all(24),
    this.actionsDivider = false,
    this.fixedActions = false,
    this.embedded = false,
    super.key,
  });
  final String title;
  final List<Widget> children, actions;
  final bool canClose;
  final VoidCallback? onClose;
  final Widget? leadingAction;
  final bool moveWithKeyboard;
  final double maxWidth, cornerRadius;
  final EdgeInsetsGeometry contentPadding;
  final bool actionsDivider, fixedActions;
  final bool embedded;
  @override
  State<MarketDialog> createState() => _MarketDialogState();
}

class _MarketDialogState extends State<MarketDialog> {
  final _cardKey = GlobalKey();
  final _layoutKey = GlobalKey();
  double? _restingTop;
  double? _restingHeight;
  double _keyboardHeight = 0;

  bool get _hasActions =>
      widget.actions.isNotEmpty || widget.leadingAction != null;

  Widget _actionRow(BuildContext context, BoxConstraints constraints) {
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 10,
      runSpacing: 10,
      children: widget.actions,
    );
    if (widget.leadingAction == null) return actions;
    if (constraints.maxWidth < 432 ||
        MediaQuery.textScalerOf(context).scale(15) > 18) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerLeft, child: widget.leadingAction!),
          const SizedBox(height: 16),
          actions,
        ],
      );
    }
    return Row(
      children: [
        widget.leadingAction!,
        const SizedBox(width: 16),
        Expanded(child: actions),
      ],
    );
  }

  Widget _actionArea(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _actionRow(context, constraints),
  );

  @override
  Widget build(BuildContext context) => widget.embedded
      ? _layout(context)
      : MarketInputFocusScope(child: _layout(context));

  Widget _layout(BuildContext context) => LayoutBuilder(
    key: _layoutKey,
    builder: (context, constraints) {
      if (widget.embedded) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ...widget.children,
            if (_hasActions) ...[
              const SizedBox(height: 16),
              _actionArea(context),
            ],
          ],
        );
      }
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      if (keyboard == 0) {
        _keyboardHeight = 0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final box = _cardKey.currentContext?.findRenderObject() as RenderBox?;
          final layout =
              _layoutKey.currentContext?.findRenderObject() as RenderBox?;
          if (box?.hasSize == true && layout != null) {
            _restingTop = box!.localToGlobal(Offset.zero, ancestor: layout).dy;
            _restingHeight = box.size.height;
          }
        });
      }
      // Keep the largest inset until dismissal so keyboard layout changes do
      // not move the MCP form down again while the user switches fields.
      if (keyboard > _keyboardHeight) _keyboardHeight = keyboard;
      final pinned = keyboard > 0 && _restingTop != null;
      final visibleHeight = (constraints.maxHeight - _keyboardHeight)
          .clamp(0.0, constraints.maxHeight)
          .toDouble();
      final latestTop = widget.moveWithKeyboard && _restingHeight != null
          ? visibleHeight - _restingHeight! - 18
          : visibleHeight - 160;
      final top = pinned
          ? _restingTop!
                .clamp(18.0, latestTop.clamp(18.0, constraints.maxHeight))
                .toDouble()
          : 18.0;
      final heightLimit = pinned
          ? (visibleHeight - top - 18)
                .clamp(
                  0.0,
                  widget.moveWithKeyboard
                      ? _restingHeight ?? constraints.maxHeight
                      : constraints.maxHeight,
                )
                .toDouble()
          : constraints.maxHeight - 36;
      return PopScope(
        canPop: widget.canClose,
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: true,
          child: Dialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            alignment: pinned ? Alignment.topCenter : Alignment.center,
            insetAnimationDuration: Duration.zero,
            insetPadding: EdgeInsets.fromLTRB(18, top, 18, 18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(widget.cornerRadius),
            ),
            child: ConstrainedBox(
              key: _cardKey,
              constraints: BoxConstraints(
                maxWidth: widget.maxWidth,
                minHeight: pinned && widget.moveWithKeyboard ? heightLimit : 0,
                maxHeight: heightLimit,
              ),
              child: Padding(
                padding: widget.contentPadding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.title,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: widget.canClose
                              ? (widget.onClose ?? () => Navigator.pop(context))
                              : null,
                          icon: marketIcon('close', size: 21),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ...widget.children,
                            if (_hasActions && !widget.fixedActions) ...[
                              const SizedBox(height: 20),
                              _actionArea(context),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (_hasActions && widget.fixedActions) ...[
                      if (widget.actionsDivider) ...[
                        const Divider(height: 1, color: marketLine),
                        const SizedBox(height: 20),
                      ] else
                        const SizedBox(height: 20),
                      _actionArea(context),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
