import 'dart:ui' show Offset;

/// Author identity is deliberately separate from the visual tool. A red
/// stroke is not automatically an AI stroke, and changing its color must not
/// erase its provenance.
enum AnnotationAuthor { user, ai, collaborative }

/// Coordinate system used by the annotation canvas.
///
/// Older editor versions normalized points against the inset content column;
/// the current editor normalizes against the full content viewport so the
/// page margins remain drawable.
enum StrokeTool { ballpoint, pencil, highlighter, eraser }

class PageStroke {
  PageStroke({
    required this.id,
    required this.tool,
    required this.colorValue,
    required this.width,
    required this.opacity,
    required List<Offset> points,
    this.author = AnnotationAuthor.user,
    this.createdAt,
  }) : points = List.unmodifiable(points);

  final String id;
  final StrokeTool tool;
  final int colorValue;
  final double width;
  final double opacity;
  final List<Offset> points;
  final AnnotationAuthor author;
  final String? createdAt;

  factory PageStroke.fromJson(Map raw) {
    final rawPoints = raw['points'];
    final points = rawPoints is List
        ? [
            for (final point in rawPoints)
              if (point is List && point.length >= 2)
                Offset(_unit(point[0]), _unit(point[1]))
              else if (point is Map)
                Offset(_unit(point['x']), _unit(point['y'])),
          ]
        : const <Offset>[];
    return PageStroke(
      id: raw['id']?.toString() ?? '',
      tool: StrokeTool.values.firstWhere(
        (value) => value.name == raw['tool'],
        orElse: () => StrokeTool.ballpoint,
      ),
      colorValue: (raw['color'] as num?)?.toInt() ?? 0xFF1A1A1A,
      // For an eraser stroke, width stores the radius. Keeping the same field
      // allows old normal strokes and new erase paths to share one format.
      width: ((raw['width'] as num?)?.toDouble() ?? 2).clamp(.5, 64),
      opacity: ((raw['opacity'] as num?)?.toDouble() ?? 1).clamp(0, 1),
      points: points,
      author: AnnotationAuthor.values.firstWhere(
        (value) => value.name == raw['author'],
        orElse: () => AnnotationAuthor.user,
      ),
      createdAt: raw['created_at']?.toString(),
    );
  }

  Map<String, Object?> toJson() => {
    'kind': 'stroke',
    'id': id,
    'tool': tool.name,
    'color': colorValue,
    'width': width,
    'opacity': opacity,
    'points': [
      for (final point in points) [point.dx, point.dy],
    ],
    'author': author.name,
    if (createdAt != null) 'created_at': createdAt,
  };

  PageStroke copyWith({
    String? id,
    StrokeTool? tool,
    int? colorValue,
    double? width,
    double? opacity,
    List<Offset>? points,
    AnnotationAuthor? author,
    String? createdAt,
  }) => PageStroke(
    id: id ?? this.id,
    tool: tool ?? this.tool,
    colorValue: colorValue ?? this.colorValue,
    width: width ?? this.width,
    opacity: opacity ?? this.opacity,
    points: points ?? this.points,
    author: author ?? this.author,
    createdAt: createdAt ?? this.createdAt,
  );

  @override
  bool operator ==(Object other) =>
      other is PageStroke &&
      id == other.id &&
      tool == other.tool &&
      colorValue == other.colorValue &&
      width == other.width &&
      opacity == other.opacity &&
      author == other.author &&
      createdAt == other.createdAt &&
      _pointsEqual(points, other.points);

  @override
  int get hashCode => Object.hash(
    id,
    tool,
    colorValue,
    width,
    opacity,
    author,
    createdAt,
    Object.hashAll(points.map((point) => Object.hash(point.dx, point.dy))),
  );
}

double _unit(Object? value) =>
    ((value as num?)?.toDouble() ?? 0).clamp(0, 1).toDouble();

bool _pointsEqual(List<Offset> a, List<Offset> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}
