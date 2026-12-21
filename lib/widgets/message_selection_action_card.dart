import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class MessageSelectionActionCard extends StatelessWidget {
  const MessageSelectionActionCard({
    super.key,
    required this.primaryLabel,
    required this.primaryAsset,
    required this.onPrimaryAction,
    this.onCopy,
    this.onAnnotate,
    this.noteAction,
    this.primaryEnabled = true,
    this.copyFirst = false,
    this.dark = false,
  });

  final String primaryLabel;
  final String primaryAsset;
  final bool primaryEnabled;
  final bool copyFirst;
  final bool dark;
  final VoidCallback onPrimaryAction;
  final VoidCallback? onCopy;
  final VoidCallback? onAnnotate;
  final Widget? noteAction;

  Color get _foreground =>
      dark ? const Color(0xFFE6E3DC) : const Color(0xFF2B2F36);
  Color get _disabled =>
      dark ? const Color(0xFF96938D) : const Color(0xFFB8BBC0);

  Widget _actionButton({
    required String label,
    required String asset,
    required VoidCallback onPressed,
    bool enabled = true,
  }) => TextButton(
    onPressed: enabled ? onPressed : null,
    style: TextButton.styleFrom(
      foregroundColor: _foreground,
      disabledForegroundColor: _disabled,
      minimumSize: Size(48, noteAction==null?48:44),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset(
          asset,
          width: 18,
          height: 18,
          excludeFromSemantics: true,
          colorFilter: ColorFilter.mode(
            enabled ? _foreground : _disabled,
            BlendMode.srcIn,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => MessageSelectionActionSurface(
    dark: dark,
    compact:noteAction!=null,
    child: FittedBox(fit:BoxFit.scaleDown,child:Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: copyFirst ? TextDirection.rtl : null,
      children: [
        _actionButton(
          label: primaryLabel,
          asset: primaryAsset,
          onPressed: onPrimaryAction,
          enabled: primaryEnabled,
        ),
        if (onCopy != null) ...[
          if (onAnnotate != null) ...[
            const SizedBox(width: 8),
            _actionButton(
              label: '注释',
              asset: 'assets/icons/chat_annotations/comment.svg',
              onPressed: onAnnotate!,
            ),
          ],
          if(noteAction==null) const SizedBox(width: 8),
          _actionButton(
            label: '复制',
            asset: 'assets/images/home_reply_copy.svg',
            onPressed: onCopy!,
          ),
        ],
        ?noteAction,
      ],
    )),
  );
}

class MessageSelectionActionSurface extends StatelessWidget {
  const MessageSelectionActionSurface({
    super.key,
    required this.dark,
    required this.child,
    this.compact=false,
  });

  // Flutter's TextSelectionToolbar gives each entry a maximum height of 44.
  // Avoid scaling the entire row just to make room for vertical padding.
  final bool compact;
  final bool dark;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: dark ? const Color(0xFF222426) : Colors.white,
    surfaceTintColor: Colors.transparent,
    elevation: 5,
    shadowColor: const Color(0x26000000),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(
        color: dark ? const Color(0xFF414345) : const Color(0xFFE8E9EB),
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: compact ? const EdgeInsets.symmetric(horizontal:3) : const EdgeInsets.all(4), child: child),
  );
}

Widget messageTextFieldSelectionMenu(
  BuildContext context,
  EditableTextState editable, {
  required bool dark,
}) {
  final anchors = editable.contextMenuAnchors;
  return TextSelectionToolbar(
    anchorAbove: anchors.primaryAnchor,
    anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
    toolbarBuilder: (_, child) => child,
    children: [
      TextFieldTapRegion(
        groupId: editable.widget.groupId,
        child: MessageSelectionActionSurface(
          dark: dark,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width - 16,
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in editable.contextMenuButtonItems)
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: dark
                            ? const Color(0xFFE6E3DC)
                            : const Color(0xFF2B2F36),
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: item.onPressed,
                      child: Text(
                        AdaptiveTextSelectionToolbar.getButtonLabel(
                          context,
                          item,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
