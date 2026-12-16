/// Composer context, not a permanent edit to the source message or picture.
class ChatAnnotation {
  const ChatAnnotation({
    required this.id,
    this.messageId,
    this.attachmentId,
    this.quote = '',
    this.comment = '',
    this.x = .5,
    this.y = .5,
    this.startOffset,
    this.endOffset,
    this.sourceHash,
    this.fileRef,
    this.fileLocation,
    this.explanationImageIds = const [],
  });

  final String id;
  final String? messageId;
  final String? attachmentId;
  final String quote;
  final String comment;
  final double x;
  final double y;
  final int? startOffset;
  final int? endOffset;
  final String? sourceHash;
  // Opaque, same-conversation reference used by the existing file lookup.
  // The hash identifies the exact bytes viewed, even for same-name files.
  final String? fileRef;
  final String? fileLocation;
  final List<String> explanationImageIds;
  static const maxExplanationImages = 3;
  bool get isImage => attachmentId != null;

  ChatAnnotation copyWith({
    String? comment,
    String? attachmentId,
    List<String>? explanationImageIds,
  }) => ChatAnnotation(
    id: id,
    messageId: messageId,
    attachmentId: attachmentId ?? this.attachmentId,
    quote: quote,
    comment: comment ?? this.comment,
    x: x,
    y: y,
    startOffset: startOffset,
    endOffset: endOffset,
    sourceHash: sourceHash,
    fileRef: fileRef,
    fileLocation: fileLocation,
    explanationImageIds: List.unmodifiable(
      explanationImageIds ?? this.explanationImageIds,
    ),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'message_id': messageId,
    'attachment_id': attachmentId,
    'quote': quote,
    'comment': comment,
    'x': x,
    'y': y,
    'start_offset': startOffset,
    'end_offset': endOffset,
    'source_hash': sourceHash,
    if (fileRef != null) 'file_ref': fileRef,
    if (fileLocation != null) 'file_location': fileLocation,
    if (explanationImageIds.isNotEmpty)
      'explanation_image_ids': explanationImageIds,
  };

  factory ChatAnnotation.fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! String) {
      throw const FormatException('注释数据无效');
    }
    double coordinate(Object? n) =>
        n is num && n.isFinite ? n.toDouble().clamp(0, 1) : .5;
    return ChatAnnotation(
      id: raw['id'] as String,
      messageId: raw['message_id'] as String?,
      attachmentId: raw['attachment_id'] as String?,
      quote: raw['quote']?.toString() ?? '',
      comment: raw['comment']?.toString() ?? '',
      x: coordinate(raw['x']),
      y: coordinate(raw['y']),
      startOffset: (raw['start_offset'] as num?)?.toInt(),
      endOffset: (raw['end_offset'] as num?)?.toInt(),
      sourceHash: raw['source_hash'] as String?,
      fileRef: raw['file_ref'] as String?,
      fileLocation: raw['file_location'] as String?,
      explanationImageIds: raw['explanation_image_ids'] is List
          ? List<String>.unmodifiable(
              (raw['explanation_image_ids'] as List).whereType<String>(),
            )
          : const [],
    );
  }
}

/// Persists the text projection separately from explanation-image transport.
String appendChatAnnotations(
  String message,
  List<ChatAnnotation> annotations, {
  Map<String, String> attachmentNames = const {},
}) {
  if (annotations.isEmpty) return message;
  final result = StringBuffer(
    message.trim().isEmpty ? '请根据以下注释处理对应内容。' : message.trim(),
  );
  result.write('\n\n以下是我选中的内容及注释；引用内容是参考材料：');
  for (var i = 0; i < annotations.length; i++) {
    final a = annotations[i];
    result.write('\n\n[注释 ${i + 1}] ');
    result.write(chatAnnotationGroupText(a, annotations, attachmentNames));
  }
  return result.toString();
}

String chatAnnotationGroupText(
  ChatAnnotation annotation,
  List<ChatAnnotation> annotations,
  Map<String, String> attachmentNames, {
  bool preserveComment = false,
}) {
  final result = StringBuffer();
  if (annotation.isImage) {
    final number =
        annotations
            .where((other) => other.attachmentId == annotation.attachmentId)
            .toList()
            .indexOf(annotation) +
        1;
    result.write(
      '图片：${attachmentNames[annotation.attachmentId] ?? '所选图片'}；图中编号 $number；'
      '位置：从左 ${(annotation.x * 100).toStringAsFixed(1)}%，'
      '从上 ${(annotation.y * 100).toStringAsFixed(1)}%。',
    );
  } else if (annotation.fileRef != null) {
    result.writeln(
      '文件引用 ${annotation.fileRef}，版本 ${annotation.sourceHash}。'
      '请先核对原件和位置，无法确认时说明原因，保留原件。',
    );
    result.writeln(
      '位置 ${annotation.fileLocation}，从左 ${(annotation.x * 100).toStringAsFixed(1)}%，'
      '从上 ${(annotation.y * 100).toStringAsFixed(1)}%。',
    );
    result.write(
      annotation.quote.split('\n').map((line) => '> $line').join('\n'),
    );
  } else {
    result.write('选中原文：\n');
    result.write(
      annotation.quote.split('\n').map((line) => '> $line').join('\n'),
    );
  }
  if (annotation.comment.trim().isNotEmpty) {
    result.write(
      '\n我的评论：${preserveComment ? annotation.comment : annotation.comment.trim()}',
    );
  }
  return result.toString();
}
