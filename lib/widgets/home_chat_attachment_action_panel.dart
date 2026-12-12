import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/foundation.dart'
    show TargetPlatform, ValueChanged, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:photo_manager/photo_manager.dart';

import 'app_toast.dart';

/// The three attachment sources exposed by the home composer.
class HomeChatAttachmentActionPanel extends StatefulWidget {
  const HomeChatAttachmentActionPanel({
    required this.onSelected,
    this.isVisible = false,
    this.selectedAssetIds = const {},
    this.onRecentImageSelected,
    this.onRecentImageDeselected,
    this.onRecentPhotosChanged,
    super.key,
  });

  final ValueChanged<int> onSelected;
  final bool isVisible;
  final Set<String> selectedAssetIds;
  final Future<void> Function(String path, String assetId)?
  onRecentImageSelected;
  final Future<void> Function(String assetId)? onRecentImageDeselected;
  final ValueChanged<bool>? onRecentPhotosChanged;

  static const _topGap = 6.0;
  static const _recentPhotosHeight = 84.0;
  static const _recentPhotosGap = 8.0;
  static const _recentPhotoSize = 76.0;
  static const _recentPhotoTapTarget = 80.0;
  static const _recentPhotoGap = 6.0;

  static const _photoPermission = PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.image,
      mediaLocation: false,
    ),
  );

  static double heightFor(
    BuildContext context, {
    bool includeRecentPhotos = true,
  }) =>
      _topGap +
      (includeRecentPhotos ? _recentPhotosHeight + _recentPhotosGap : 0) +
      math
          .max(60.0, 36 + MediaQuery.textScalerOf(context).scale(13))
          .toDouble();

  @override
  State<HomeChatAttachmentActionPanel> createState() =>
      _HomeChatAttachmentActionPanelState();
}

class _HomeChatAttachmentActionPanelState
    extends State<HomeChatAttachmentActionPanel>
    with WidgetsBindingObserver {
  static const _camera = 'assets/images/home_attachment_camera.svg';
  static const _photo = 'assets/images/home_attachment_image.svg';
  static const _file = 'assets/images/home_attachment_file.svg';
  static const _wechat = 'assets/images/home_attachment_wechat.svg';
  static const _menuGap = 6.0;
  static const _screenPadding = 8.0;
  // photo_manager has one native observer shared by its Dart callbacks.
  static final _photoObservers = <ValueChanged<MethodCall>>{};
  static Future<void> _photoObserverChange = Future<void>.value();
  static bool _askedForPhotoAccess = false;

  final _fileLink = LayerLink();
  AssetPathEntity? _recentAlbum;
  List<AssetEntity> _recentPhotos = const [];
  final _pendingPhotoSelections = <String, Object>{};
  Timer? _photoRefreshTimer;
  bool _loadingRecentPhotos = false;
  bool _didLoadRecentPhotos = false;
  bool? _queuedPhotoRefresh;

  bool get _supportsRecentPhotos =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.isVisible) _scheduleRecentPhotosLoad();
  }

  @override
  void didUpdateWidget(covariant HomeChatAttachmentActionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isVisible == oldWidget.isVisible) return;
    if (widget.isVisible) {
      _scheduleRecentPhotosLoad();
    } else {
      _photoRefreshTimer?.cancel();
      _photoRefreshTimer = null;
      _recentAlbum = null;
      unawaited(_watchPhotos(false));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.isVisible) {
      _recentAlbum = null;
      unawaited(_loadRecentPhotos());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _photoRefreshTimer?.cancel();
    unawaited(_watchPhotos(false));
    super.dispose();
  }

  void _onPhotoLibraryChanged(MethodCall change) {
    if (!mounted || !widget.isVisible) return;
    final appState = WidgetsBinding.instance.lifecycleState;
    if (appState != null && appState != AppLifecycleState.resumed) return;
    final arguments = change.arguments;
    if (arguments is Map && arguments['platform'] == 'android') {
      final mediaType = arguments['mediaType'];
      // 1 is image; 0 is a general change, including permission reselection.
      if (mediaType is int && mediaType != 0 && mediaType != 1) return;
    }
    _photoRefreshTimer ??= Timer(const Duration(milliseconds: 120), () {
      _photoRefreshTimer = null;
      unawaited(_loadRecentPhotos());
    });
  }

  Future<void> _watchPhotos(bool active) {
    final callback = _onPhotoLibraryChanged;
    if (active) {
      if (!_photoObservers.add(callback)) return _photoObserverChange;
      PhotoManager.addChangeCallback(callback);
    } else {
      if (!_photoObservers.remove(callback)) return _photoObserverChange;
      PhotoManager.removeChangeCallback(callback);
    }
    return _photoObserverChange = _photoObserverChange.then((_) async {
      try {
        if (_photoObservers.isNotEmpty && !PhotoManager.notifyingOfChange) {
          await PhotoManager.startChangeNotify();
        } else if (_photoObservers.isEmpty && PhotoManager.notifyingOfChange) {
          await PhotoManager.stopChangeNotify();
        }
      } on Object {
        // Opening the panel and returning to the app still refresh the list.
      }
    });
  }

  void _scheduleRecentPhotosLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isVisible) {
        unawaited(_loadRecentPhotos(requestAccess: true));
      }
    });
  }

  Future<void> _loadRecentPhotos({bool requestAccess = false}) async {
    if (!mounted || !widget.isVisible || !_supportsRecentPhotos) return;
    if (_loadingRecentPhotos) {
      _queuedPhotoRefresh = requestAccess || _queuedPhotoRefresh == true;
      return;
    }
    setState(() => _loadingRecentPhotos = true);
    try {
      const request = HomeChatAttachmentActionPanel._photoPermission;
      var permission = await PhotoManager.getPermissionState(
        requestOption: request,
      );
      if (!mounted || !widget.isVisible) return;
      // On Android the plugin also reports denied before the first request.
      if (requestAccess &&
          !permission.hasAccess &&
          permission != PermissionState.restricted &&
          !_askedForPhotoAccess) {
        _askedForPhotoAccess = true;
        permission = await PhotoManager.requestPermissionExtend(
          requestOption: request,
        );
      }
      if (!mounted || !widget.isVisible) return;
      await _watchPhotos(permission.hasAccess);
      if (!mounted || !widget.isVisible) return;
      if (!permission.hasAccess) {
        _recentAlbum = null;
        _applyRecentPhotos(const []);
        return;
      }

      var album = _recentAlbum;
      if (album == null) {
        final albums = await PhotoManager.getAssetPathList(
          type: RequestType.image,
          onlyAll: true,
          filterOption: FilterOptionGroup(
            createTimeCond: DateTimeCond.def().copyWith(ignore: true),
            orders: const [OrderOption(type: OrderOptionType.createDate)],
          ),
        );
        if (!mounted || !widget.isVisible) return;
        album = _recentAlbum = albums.firstOrNull;
      }
      final photos = album == null
          ? const <AssetEntity>[]
          : await album.getAssetListPaged(page: 0, size: 8);
      if (mounted && widget.isVisible) _applyRecentPhotos(photos);
    } on Object {
      _recentAlbum = null;
      if (mounted && widget.isVisible) _applyRecentPhotos(const []);
    } finally {
      if (mounted) {
        setState(() => _loadingRecentPhotos = false);
        if (_queuedPhotoRefresh case final queuedRequest?) {
          _queuedPhotoRefresh = null;
          unawaited(_loadRecentPhotos(requestAccess: queuedRequest));
        }
      }
    }
  }

  void _applyRecentPhotos(List<AssetEntity> photos) {
    widget.onRecentPhotosChanged?.call(photos.isNotEmpty);
    setState(() {
      _recentPhotos = photos;
      _didLoadRecentPhotos = true;
    });
  }

  Future<void> _toggleRecentPhoto(AssetEntity asset) async {
    final id = asset.id;
    if (widget.selectedAssetIds.contains(id)) {
      try {
        await widget.onRecentImageDeselected?.call(id);
      } on Object {
        if (mounted) AppToast.show(context, '附件草稿保存失败，请重试');
      }
      return;
    }
    if (_pendingPhotoSelections.containsKey(id)) {
      setState(() => _pendingPhotoSelections.remove(id));
      return;
    }

    final callback = widget.onRecentImageSelected;
    if (callback == null) return;
    final selection = Object();
    setState(() => _pendingPhotoSelections[id] = selection);
    try {
      final file = await asset.file;
      if (!mounted || _pendingPhotoSelections[id] != selection) return;
      if (file == null) throw StateError('Photo asset is unavailable');
      await callback(file.path, id);
    } on Object {
      if (mounted && _pendingPhotoSelections[id] == selection) {
        AppToast.show(context, '无法读取这张照片，请从相册重新选择');
      }
    } finally {
      if (mounted && _pendingPhotoSelections[id] == selection) {
        setState(() => _pendingPhotoSelections.remove(id));
      }
    }
  }

  Widget _recentPhotoStrip() {
    final showStrip =
        _recentPhotos.isNotEmpty ||
        (_loadingRecentPhotos && !_didLoadRecentPhotos);
    if (!showStrip) return const SizedBox.shrink();

    return SizedBox(
      height: HomeChatAttachmentActionPanel._recentPhotosHeight,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            spacing: HomeChatAttachmentActionPanel._recentPhotoGap,
            children: _recentPhotos.isEmpty
                ? List<Widget>.generate(
                    7,
                    (_) => Container(
                      width: HomeChatAttachmentActionPanel._recentPhotoSize,
                      height: HomeChatAttachmentActionPanel._recentPhotoSize,
                      decoration: BoxDecoration(
                        color: const Color(0xFFE9EAEC),
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  )
                : [
                    for (final photo in _recentPhotos)
                      _RecentPhotoTile(
                        key: ValueKey('recent-photo:${photo.id}'),
                        asset: photo,
                        selected:
                            widget.selectedAssetIds.contains(photo.id) ||
                            _pendingPhotoSelections.containsKey(photo.id),
                        onTap: widget.onRecentImageSelected == null
                            ? null
                            : () => _toggleRecentPhoto(photo),
                      ),
                  ],
          ),
        ),
      ),
    );
  }

  Future<void> _selectFileSource(BuildContext anchorContext) async {
    final navigator = Navigator.of(anchorContext);
    final choice = await showGeneralDialog<int>(
      context: anchorContext,
      useRootNavigator: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: MaterialLocalizations.of(
        anchorContext,
      ).modalBarrierDismissLabel,
      requestFocus: false,
      transitionDuration: MediaQuery.disableAnimationsOf(anchorContext)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      transitionBuilder: (_, _, _, child) => child,
      pageBuilder: (routeContext, animation, _) {
        return LayoutBuilder(
          builder: (menuContext, _) {
            if (!anchorContext.mounted) return const SizedBox.shrink();
            final overlay = navigator.overlay?.context.findRenderObject();
            final anchor = anchorContext.findRenderObject();
            if (overlay is! RenderBox ||
                anchor is! RenderBox ||
                !anchor.attached ||
                !anchor.hasSize) {
              return const SizedBox.shrink();
            }
            final rect = MatrixUtils.transformRect(
              anchor.getTransformTo(overlay),
              Offset.zero & anchor.size,
            );
            final safe = MediaQuery.paddingOf(menuContext);
            // Keep the button's center as the pivot even near the right edge.
            final width = math
                .min(
                  152.0,
                  2 *
                      math.min(
                        rect.center.dx - safe.left - _screenPadding,
                        overlay.size.width -
                            rect.center.dx -
                            safe.right -
                            _screenPadding,
                      ),
                )
                .toDouble();
            final height = rect.top - safe.top - _menuGap - _screenPadding;
            if (width <= 0 || height <= 0) return const SizedBox.shrink();

            return Align(
              alignment: Alignment.topLeft,
              child: CompositedTransformFollower(
                link: _fileLink,
                showWhenUnlinked: false,
                targetAnchor: Alignment.topCenter,
                followerAnchor: Alignment.bottomCenter,
                offset: const Offset(0, -_menuGap),
                child: FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    alignment: Alignment.bottomCenter,
                    scale: Tween<double>(begin: .92, end: 1).animate(
                      animation.drive(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: Semantics(
                      label: '选择文件来源',
                      scopesRoute: true,
                      namesRoute: true,
                      explicitChildNodes: true,
                      role: SemanticsRole.menu,
                      child: _fileMenu(
                        width: width,
                        maxHeight: height,
                        onSelected: (value) =>
                            Navigator.pop(routeContext, value),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    if (choice != null && mounted && anchorContext.mounted) {
      widget.onSelected(choice);
    }
  }

  Widget _fileMenu({
    required double width,
    required double maxHeight,
    required ValueChanged<int> onSelected,
  }) => ConstrainedBox(
    constraints: BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: maxHeight,
    ),
    child: Material(
      elevation: 4,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE2E5E9)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: Column(
          children: [
            for (final (value, name, icon) in [
              (2, '本地文件', _file),
              (3, '微信文件', _wechat),
            ])
              InkWell(
                onTap: () => onSelected(value),
                child: Container(
                  alignment: Alignment.centerLeft,
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: EdgeInsets.symmetric(
                    horizontal: width < 108 ? 6 : 12,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      if (width >= 74) ...[
                        SvgPicture.asset(icon, width: 20, height: 20),
                        const SizedBox(width: 6),
                      ],
                      Flexible(child: Text(name)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _sourceCard(int index, String label, String icon) => Builder(
    builder: (context) => Material(
      color: const Color(0xFFF2F3F4),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: index == 2
            ? () => _selectFileSource(context)
            : () => widget.onSelected(index),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SvgPicture.asset(icon, width: 23, height: 23),
            const SizedBox(height: 3),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.1,
                  color: Color(0xFF303134),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final showRecentPhotos =
        _recentPhotos.isNotEmpty ||
        (_loadingRecentPhotos && !_didLoadRecentPhotos);
    final photos = showRecentPhotos
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _recentPhotoStrip(),
              const SizedBox(
                height: HomeChatAttachmentActionPanel._recentPhotosGap,
              ),
            ],
          )
        : const SizedBox.shrink();
    final actionHeight = math
        .max(60.0, 36 + MediaQuery.textScalerOf(context).scale(13))
        .toDouble();
    return Padding(
      padding: const EdgeInsets.only(
        top: HomeChatAttachmentActionPanel._topGap,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // A zero-duration AnimatedSize can request layout during a resize.
          if (MediaQuery.disableAnimationsOf(context))
            photos
          else
            AnimatedSize(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: photos,
            ),
          SizedBox(
            height: actionHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, label, icon) in [
                  (1, '拍照', _camera),
                  (0, '相册', _photo),
                  (2, '文件', _file),
                ]) ...[
                  if (index != 1) const SizedBox(width: 8),
                  Expanded(
                    child: index == 2
                        ? CompositedTransformTarget(
                            link: _fileLink,
                            child: _sourceCard(index, label, icon),
                          )
                        : _sourceCard(index, label, icon),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentPhotoTile extends StatefulWidget {
  const _RecentPhotoTile({
    required this.asset,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final AssetEntity asset;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_RecentPhotoTile> createState() => _RecentPhotoTileState();
}

class _RecentPhotoTileState extends State<_RecentPhotoTile> {
  late Future<Uint8List?> _thumbnail = _loadThumbnail();

  Future<Uint8List?> _loadThumbnail() => widget.asset.thumbnailDataWithSize(
    const ThumbnailSize.square(132),
    quality: 82,
  );

  @override
  void didUpdateWidget(covariant _RecentPhotoTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id) {
      _thumbnail = _loadThumbnail();
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: widget.onTap != null,
    image: true,
    selected: widget.selected,
    label: widget.asset.title ?? '照片',
    hint: widget.selected ? '取消选择' : '添加到输入框',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: SizedBox.square(
        dimension: HomeChatAttachmentActionPanel._recentPhotoTapTarget,
        child: Center(
          child: SizedBox.square(
            dimension: HomeChatAttachmentActionPanel._recentPhotoSize,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: const Color(0xFFE9EAEC),
                    child: FutureBuilder<Uint8List?>(
                      future: _thumbnail,
                      builder: (context, snapshot) {
                        final bytes = snapshot.data;
                        return bytes == null
                            ? const SizedBox.shrink()
                            : Image.memory(
                                bytes,
                                fit: BoxFit.cover,
                                excludeFromSemantics: true,
                              );
                      },
                    ),
                  ),
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: const Color(0xFF87919C),
                          width: 1.5,
                        ),
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  ),
                  if (widget.onTap != null)
                    Positioned(
                      top: 3,
                      right: 3,
                      child: Container(
                        width: 16,
                        height: 16,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: widget.selected
                              ? const Color(0xFF3E68D7)
                              : const Color(0x99000000),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1),
                        ),
                        child: widget.selected
                            ? const Icon(
                                Icons.check,
                                color: Colors.white,
                                size: 11,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
