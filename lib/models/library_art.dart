import 'dart:convert';

class Framing {
  const Framing([this.x = 0, this.y = 0, this.zoom = 1]);
  final double x, y, zoom;
  List<double> get values => [x, y, zoom];
  factory Framing.from(List values) => Framing(
    (values[0] as num).clamp(-1, 1).toDouble(),
    (values[1] as num).clamp(-1, 1).toDouble(),
    (values[2] as num).clamp(1, 5).toDouble(),
  );
}

class LibraryArt {
  const LibraryArt(
    this.index, {
    this.cover = const Framing(),
    this.banner = const Framing(),
  });
  final int index;
  final Framing cover, banner;
  static const names = ['建筑', '构成', '月海', '蕨叶', '雪山', '雕塑'];
  static final _topics = [
    RegExp('城市|建筑|空间|旅行|街区'),
    RegExp('设计|方法|几何|技术|数学'),
    RegExp('文学|阅读|诗|海|历史|故事|小说'),
    RegExp('自然|生物|生活|健康|植物|医学'),
    RegExp('摄影|地理|探险|运动|山'),
    RegExp('艺术|雕塑|绘画|人文|美术'),
  ];
  factory LibraryArt.match(String title) {
    final index = _topics.indexWhere((p) => p.hasMatch(title));
    return LibraryArt(index < 0 ? 1 : index);
  }
  factory LibraryArt.load(String? raw, String title) {
    if (raw != null) {
      try {
        final parts = jsonDecode(raw) as List;
        return LibraryArt(
          (parts.first as int).clamp(0, 5),
          cover: Framing.from(parts[1]),
          banner: Framing.from(parts[2]),
        );
      } on Object {
        /* Legacy or damaged settings keep the image readable. */
      }
    }
    return LibraryArt.match(title);
  }
  String encode() => jsonEncode([index, cover.values, banner.values]);
  LibraryArt framed(Framing value, bool wide) => LibraryArt(
    index,
    cover: wide ? cover : value,
    banner: wide ? value : banner,
  );
}
