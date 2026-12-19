import 'dart:convert';

import 'package:genkit/genkit.dart';

import 'code_execution_service.dart';
import 'tool_execution.dart';

/// WebService checks DNS before submission. The per-execution proxy repeats
/// destination and IP checks on redirects and on every allowed resource host.
Future<Uri> screenshotTarget(
  String raw,
  Future<Uri> Function(String) validateUrl,
) async {
  final url = Uri.tryParse(raw);
  if (url == null ||
      raw.length > 2048 ||
      !RegExp(
        r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
      ).hasMatch(url.host) ||
      url.hasPort ||
      url.userInfo.isNotEmpty ||
      raw.contains('\\') ||
      url.queryParameters.keys.any(
        RegExp(
          r'^(?:.*token|auth|session|signature|password|api[_-]?key|secret)$',
          caseSensitive: false,
        ).hasMatch,
      ) ||
      url.fragment.contains('=')) {
    throw const FormatException('请提供不含登录信息的公开网页链接。');
  }
  return validateUrl(url.toString());
}

Future<Map<String, dynamic>> captureWebpage({
  required ToolExecution owner,
  required DockerCodeExecutionService executor,
  required CancellationToken cancellation,
  required Future<Uri> Function(String) validateUrl,
  required void Function() check,
  required Map<String, dynamic> input,
  String? invocation,
}) async {
  check();
  final url = await screenshotTarget(input['url'] as String, validateUrl);
  final mode = input['mode'] ?? 'viewport';
  final section = input['section']?.toString().trim() ?? '';
  if (!const {'viewport', 'full', 'section'}.contains(mode) ||
      mode == 'section' && (section.isEmpty || section.length > 120)) {
    throw const FormatException('请指定页面上能唯一定位这部分的文字。');
  }
  final host = url.host;
  final domains = <String>{
    host,
    if (host.startsWith('www.') && host.split('.').length > 2)
      host.substring(4)
    else if (host.split('.').length == 2)
      'www.$host',
    if (host == 'pinterest.com' || host.endsWith('.pinterest.com')) ...[
      'www.pinterest.com',
      'i.pinimg.com',
      's.pinimg.com',
    ],
  };
  final args = {
    'url': url.toString(),
    'mode': mode,
    if (mode == 'section') 'section': section,
  };
  check();
  return owner.workspace(
    slot: 'capture_webpage',
    originalInvocation: invocation,
    arguments: args,
    invoke: (operation) async {
      final suffix = ToolExecution.digest(operation).substring(0, 16);
      final file = 'web-$suffix.png';
      final output = await executor.execute(
        tenantId: owner.tenantId,
        taskId: owner.taskId,
        profile: SandboxExecutionProfile.webScreenshot,
        code: 'web_screenshot',
        language: 'javascript',
        arguments: [
          jsonEncode({...args, 'file': file}),
        ],
        authorizedDomains: domains.toList(),
        materials: const [],
        skillFiles: const {},
        artifactIds: const [],
        cancellation: cancellation,
        beforeSubmit: check,
      );
      check();
      final status = output.split('\n').first.trim();
      final files =
          (owner.store.get(owner.key)?.value['artifacts'] as List? ?? const [])
              .whereType<Map>()
              .where((a) => a['name'] == file && a['media_type'] == 'image/png')
              .toList();
      if (!const {'ok', 'partial'}.contains(status) || files.length != 1) {
        return {
          'ok': false,
          'source': url.toString(),
          'message': switch (status) {
            'restricted' => '这个页面要求登录或验证，未截取受限内容。',
            'blocked' => '页面跳转超出了允许访问的范围。',
            'blank' => '页面是空白的，未返回截图。',
            'timeout' => '网页加载超时，未取得截图。',
            'section_missing' => '没能唯一定位指定区域，请提供那一处的文字。',
            'too_large' => '页面过长或图片过大，可以改截首屏或指定区域。',
            _ => '网页未能正常显示，没有取得截图。',
          },
        };
      }
      return {
        'ok': true,
        'source': url.toString(),
        'artifact_id': files.single['id'],
        'name': file,
        'media_type': 'image/png',
        if (status == 'partial') 'notice': '部分网页资源受限，截图可能不完整。',
      };
    },
  );
}
