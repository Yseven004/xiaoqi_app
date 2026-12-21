import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:pi_resources/note_templates.dart';
import '../data/capability_cloud_sync.dart';
import '../data/capability_models.dart';
import '../data/capability_store.dart';
import 'skill_presentation.dart';

/// Icon and text aligned to the surrounding message typography.
class CapabilityInlineLabel extends StatelessWidget {
  const CapabilityInlineLabel({
    required this.name,
    required this.role,
    required this.style,
    required this.color,
    required this.iconBuilder,
    this.inTextSpan = true,
    this.onTap,
    super.key,
  });

  static const skillInk = Color(0xFF447AA5);
  static const skillIconAsset =
      'assets/icons/capabilities/skill_plugin_capsule.svg';

  final String name;
  final String role;
  final TextStyle style;
  final Color color;
  final Widget Function(double size) iconBuilder;
  final bool inTextSpan;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final size =
        style.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 16;
    final label = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 3),
                child: SizedBox.square(
                  dimension: size,
                  child: iconBuilder(size),
                ),
              ),
            ),
            TextSpan(text: name),
          ],
        ),
        // The outer WidgetSpan already scales all of its child content.
        textScaler: inTextSpan ? TextScaler.noScaling : null,
        style: style.copyWith(color: color),
      ),
    );
    return Semantics(
      label: '$name，$role',
      excludeSemantics: true,
      button: onTap != null,
      onTap: onTap,
      child: onTap == null
          ? label
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: label,
            ),
    );
  }
}

/// Resolved icon and ink shared by editable, sent and generated capability labels.
class InstalledCapabilityInlineLabel extends StatefulWidget {
  const InstalledCapabilityInlineLabel({
    required this.selection,
    required this.style,
    this.toolName,
    this.inTextSpan = true,
    this.onTap,
    super.key,
  });
  final Map<String, Object?> selection;
  final TextStyle style;
  final String? toolName;
  final bool inTextSpan;
  final VoidCallback? onTap;

  @override
  State<InstalledCapabilityInlineLabel> createState() =>
      _InstalledCapabilityInlineLabelState();
}

class _InstalledCapabilityInlineLabelState
    extends State<InstalledCapabilityInlineLabel> {
  static final _requests =
      Expando<Map<(_LabelIdentity, int), Future<_LabelArtwork>>>();
  late Future<_LabelArtwork> _art;
  ModalRoute<dynamic>? _route;
  bool _started = false;
  CapabilityCloudSync get _cloud => CapabilityCloudSync.instance;
  Map<String, Object?> get _selection => widget.selection;
  String get _kind => switch (_selection['type']) {
    'builtin_skill' when _selection['id'] == superNotesId => 'plugin',
    'skill' || 'builtin_skill' => 'skill',
    'action' when isBuiltinSkillCreator(_selection) => 'skill',
    'plugin' when _selection['component_id'] != null => 'skill',
    'mcp' => 'mcp',
    _ => 'plugin',
  };
  String get _role => switch (_kind) {
    'skill' => '技能',
    'mcp' => 'MCP',
    _ => '插件',
  };

  _LabelIdentity _identity(Map<String, Object?> map) => (
    map['type'],
    map['id'],
    map['version_id'],
    map['component_id'],
    map['catalog_id'],
  );

  @override
  void initState() {
    super.initState();
    _cloud.emailSessionRevision.addListener(_accountChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_started && identical(route, _route)) return;
    _route = route;
    _started = true;
    _art = _artwork();
  }

  @override
  void didUpdateWidget(InstalledCapabilityInlineLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_identity(_selection) != _identity(oldWidget.selection)) {
      _art = _artwork();
    }
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_accountChanged);
    super.dispose();
  }

  void _accountChanged() {
    if (_started && mounted) setState(() => _art = _artwork());
  }

  Future<_LabelArtwork> _artwork() {
    final session = _cloud.emailSessionRevision.value;
    final route = _route;
    if (route == null) return _resolve(session);
    final requests = _requests[route] ??= {};
    final key = (_identity(_selection), session);
    return requests.putIfAbsent(key, () async {
      try {
        return await _resolve(session);
      } finally {
        requests.remove(key);
      }
    });
  }

  String? _catalogId(Map<String, Object?> selection) =>
      selection['catalog_id']?.toString() ??
      (isBuiltinSkillCreator(selection) ||
              selection['type'] == 'builtin_skill' ||
              selection['type'] == 'builtin_plugin'
          ? selection['id']?.toString()
          : null);

  Future<_LabelArtwork> _resolve(int session) async {
    final selection = _selection;
    final id = selection['id'];
    var catalogId = _catalogId(selection);
    var asset = marketCatalogIconPath(catalogId);
    final scopedFallback = (name: null, asset: asset, data: null, tint: null);
    bool sameAccount() => _cloud.emailSessionRevision.value == session;
    String? name, data;
    try {
      if (id is String &&
          id.isNotEmpty &&
          const {'skill', 'plugin', 'mcp'}.contains(selection['type'])) {
        if (_kind == 'mcp') {
          final connections = await _cloud.listMcpConnections();
          if (!sameAccount()) return scopedFallback;
          final connection = connections
              .where((item) => item.id == id)
              .firstOrNull;
          if (connection != null) {
            name = connection.name;
            catalogId = connection.catalogId ?? catalogId;
            final presentation = marketConnectionPresentation(connection);
            asset = marketPresentationAsset(presentation) ?? asset;
            data = presentation['icon_data'] as String?;
          }
        } else {
          final record = await CapabilityStore.instance.findForOwner(
            id, await _cloud.capabilityOwnerEmail);
          if (!sameAccount()) return scopedFallback;
          if (record != null && selection['component_id'] != null) {
            final version = record.versions
                .where((v) => v.id == selection['version_id'])
                .firstOrNull;
            final component = version?.components
                .where((c) => c['id'] == selection['component_id'])
                .firstOrNull;
            if (component != null) {
              catalogId =
                  marketComponentCatalogId(
                    record.source['curated_capability_id'],
                    (component['root'] ?? component['name'])?.toString() ?? '',
                  ) ??
                  catalogId;
              name = catalogId == noteVisualizationSkillId
                  ? noteVisualizationDisplayName
                  : componentDisplayName(component, record.displayName);
              asset = marketCatalogIconPath(catalogId) ?? asset;
            }
          } else if (record != null) {
            if (!record.isDeleted) name = record.displayName;
            catalogId =
                record.source['curated_capability_id']?.toString() ?? catalogId;
            final presentation = marketRecordPresentation(record);
            asset = marketPresentationAsset(presentation) ?? asset;
            data = presentation['icon_data'] as String?;
          }
        }
      }
      final uri = data == null || data.isEmpty ? null : UriData.parse(data);
      final tint = uri != null
          ? await _iconTint(
              bytes: uri.contentAsBytes(),
              svg: uri.mimeType == 'image/svg+xml',
            )
          : asset == null
          ? null
          : catalogId != null && marketCatalogIconPath(catalogId) == asset
          ? await catalogIconTint(catalogId)
          : await _assetTint(asset);
      if (!sameAccount()) return scopedFallback;
      return (
        name: name,
        asset: asset,
        data: uri == null ? null : data,
        tint: tint,
      );
    } catch (_) {
      if (!sameAccount()) return scopedFallback;
      return (name: name, asset: asset, data: data, tint: null);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _art,
    builder: (context, snapshot) {
      final art = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      final template=selectedBuiltinId(_selection)==superNotesId?
          NoteTemplate.parse(_selection['note_template']):null;
      final name =template?.tag??
          builtinSelectionIdentity(_selection)?.name ??
          _selection['display_name']?.toString() ??
          art?.name ??
          _selection['name']?.toString() ??
          _role;
      return CapabilityInlineLabel(
        name: widget.toolName == null ? name : '$name · ${widget.toolName}',
        role: _role,
        style: widget.style,
        color: readableCapabilityInk(
          art?.tint,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        inTextSpan: widget.inTextSpan,
        onTap: widget.onTap,
        iconBuilder: (_) => CapabilityArtwork(
          catalogId: art?.asset == null ? _catalogId(_selection) : null,
          presentation: {'asset_path': ?art?.asset, 'icon_data': ?art?.data},
          kind: _kind,
        ),
      );
    },
  );
}

typedef _LabelIdentity = (Object?, Object?, Object?, Object?, Object?);
typedef _LabelArtwork = ({
  String? name,
  String? asset,
  String? data,
  Color? tint,
});

Future<Color?> _assetTint(String path) async => _iconTint(
  bytes: Uint8List.sublistView(await rootBundle.load(path)),
  svg: path.endsWith('.svg'),
);

final _catalogColors = <String, Future<Color?>>{};

/// Bundled catalog art is immutable. Share its sample across all entry points.
Future<Color?> catalogIconTint(String catalogId) {
  final asset = marketCatalogIconPath(catalogId);
  if (asset == null) return SynchronousFuture(null);
  return _catalogColors.putIfAbsent(asset, () async {
    final color = await _assetTint(asset).onError((_, _) => null);
    _catalogColors[asset] = SynchronousFuture(color);
    return color;
  });
}

Future<Color?> _iconTint({required Uint8List bytes, required bool svg}) async {
  final image = await _rasterizeIcon(bytes, svg: svg);
  if (image == null) return null;
  try {
    return await _sampleIconColor(image);
  } finally {
    image.dispose();
  }
}

Future<ui.Image?> _rasterizeIcon(Uint8List bytes, {required bool svg}) async {
  const side = 64;
  if (svg) {
    final loader = SvgBytesLoader(bytes);
    final picture = await vg.loadPicture(loader, null);
    try {
      if (picture.size.isEmpty || !picture.size.isFinite) return null;
      final scale = side / math.max(picture.size.width, picture.size.height);
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..scale(scale)
        ..drawPicture(picture.picture);
      final scaled = recorder.endRecording();
      try {
        final image = await scaled.toImage(
          math.max(1, (picture.size.width * scale).round()),
          math.max(1, (picture.size.height * scale).round()),
        );
        return image;
      } finally {
        scaled.dispose();
      }
    } finally {
      picture.picture.dispose();
    }
  }
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) => width >= height
        ? ui.TargetImageSize(width: math.min(side, width))
        : ui.TargetImageSize(height: math.min(side, height)),
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<Color?> _sampleIconColor(ui.Image image) async {
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  if (data == null) return null;
  final bins = <int, int>{};
  final samples = <int, Color>{};
  for (var i = 0; i < data.lengthInBytes; i += 4) {
    final r = data.getUint8(i),
        g = data.getUint8(i + 1),
        b = data.getUint8(i + 2);
    final maximum = math.max(r, math.max(g, b));
    final minimum = math.min(r, math.min(g, b));
    if (data.getUint8(i + 3) < 128 || maximum - minimum < 31 || maximum < 65) {
      continue;
    }
    final bin = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    bins[bin] = (bins[bin] ?? 0) + 1;
    samples[bin] = Color.fromARGB(255, r, g, b);
  }
  if (bins.isEmpty) return null;
  final dominant = bins.entries.reduce((a, b) => a.value >= b.value ? a : b);
  return samples[dominant.key];
}

Color readableCapabilityInk(Color? sampled, Color background) {
  final backgroundLuminance = background.computeLuminance();
  final lightBackground = backgroundLuminance > .4;
  final source = HSLColor.fromColor(sampled ?? CapabilityInlineLabel.skillInk);
  final hue = source.withSaturation(source.saturation.clamp(.36, .85));
  var lightness = source.lightness.clamp(
    lightBackground ? .27 : .60,
    lightBackground ? .48 : .77,
  );
  while (lightBackground ? lightness >= .26 : lightness <= .82) {
    final candidate = hue.withLightness(lightness).toColor();
    final luminance = candidate.computeLuminance();
    final contrast =
        (math.max(luminance, backgroundLuminance) + .05) /
        (math.min(luminance, backgroundLuminance) + .05);
    if (contrast >= 4.5) return candidate;
    lightness += lightBackground ? -.02 : .02;
  }
  return lightBackground ? const Color(0xFF235487) : const Color(0xFFB7DBFF);
}
