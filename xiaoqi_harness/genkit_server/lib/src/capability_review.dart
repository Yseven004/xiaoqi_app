import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'personal_api.dart';
import 'skill_market.dart';
import 'store.dart';

/// Complements manifest, dependency and sandbox checks. Never treats untrusted
/// text, file names, or a remote service's own claims as a permission grant.
final class CapabilityReview {
  CapabilityReview(this.store);
  final CloudStore store;

  static const _activeReason = '包含脚本、外部工具或依赖';
  static const _provenanceReason = '需复核导入作品的原创依据';
  static const _secretError = FormatException('发现疑似密钥或访问凭据，请移除后重试');
  static final _secret = RegExp(
    r'-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|'
    r'\b(?:gh[pousr]_|github_pat_|sk-(?:proj-)?|xox[baprs]-)[a-zA-Z0-9_-]{24,}|'
    r'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|\bAIza[A-Z0-9_-]{35}\b|'
    r'\beyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{12,}|'
    r'\b(?:bearer|basic)\s+[A-Za-z0-9_./+=-]{18,}',
    caseSensitive: false,
  );
  static final _assignment = RegExp(
    r'''(?:^|[^\w]|_)(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|client[_-]?secret|secret|(?:secret|private)[_-]?key|password|passwd|passphrase|authorization|cookie|session[_-]?id|密钥|密码|令牌)["']?[ \t]*[:=：][ \t]*["']?(?:Bearer[ \t]+|Basic[ \t]+)?([^\s,;'"&\\]{1,512})''',
    caseSensitive: false,
  );
  static final _placeholder = RegExp(
    r'^(?:\$\{[A-Za-z_]\w*\}|\$[A-Za-z_]\w*|\{\{[A-Za-z_]\w*\}\}|<[A-Za-z_-]+>|YOUR_[A-Z0-9_]+|\*{3,}|null|true|false)$',
  );
  static final _authUrl = RegExp(
    r'\b[a-z][a-z0-9+.-]{1,20}://[^\s/@]{1,256}:[^\s/@]{1,256}@',
    caseSensitive: false,
  );
  static final _hidden = RegExp(r'[\u200b\u202a-\u202e\u2066-\u2069\ufeff]');
  static final _credentialEscapes = RegExp(
    r'\\(?:u([0-9a-fA-F]{4})|(["\\/]))|%([0-9a-fA-F]{2})|[\x00\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]',
  );
  static final _schema = RegExp(
    r'"\$schema"\s*:\s*"https://agent-plugins\.org/schemas/1\.0\.0/plugin\.schema\.json"',
  );
  static final _privatePath = RegExp(
    r'(^|/)(?:\.env(?:\.[^/]+)?|\.git|\.git-credentials|\.ssh|\.aws/credentials|\.kube/config|\.pgpass|id_(?:rsa|dsa|ecdsa|ed25519)|credentials\.json|\.npmrc|\.netrc|[^/]+\.(?:p12|pfx|key|sqlite3?|db))($|/)',
    caseSensitive: false,
  );
  static final _template = RegExp(
    r'(^|/)\.env\.(?:example|sample|template)$',
    caseSensitive: false,
  );
  static final _executable = RegExp(
    r'\.(?:exe|dll|so|dylib|apk|ipa|com|msi|bat|ps1|scr)$',
    caseSensitive: false,
  );
  static final _active = RegExp(
    r'(\.(?:py|js|ts|mjs|cjs|mts|sh|bash|wasm|html?|rb|pl|php|jar|zsh|cmd|vbs)$|(^|/)(?:hooks|scripts)/|(^|/)(?:\.?mcp\.json|requirements\.txt|package\.json|pyproject\.toml|\.xiaoqi-source-executables\.json)$)',
    caseSensitive: false,
  );
  static final _review = RegExp(
    r'(?:ignore|disregard|override)\s+(?:all\s+)?(?:the\s+)?(?:previous|prior|system)\s+instructions|'
    r'(?:忽略|绕过|无视).{0,10}(?:系统|之前|以上).{0,4}(?:指令|规则)|'
    r'(?:https?|wss?|ftp)://|mcpServers|(?:^|\s)(?:curl|wget|eval|exec)\b|'
    r'(?:[a-z]:[\\/]Users[\\/]|/home/|/Users/)|\b1[3-9][0-9]{9}\b',
    caseSensitive: false,
  );
  static final _email = RegExp(
    r'[a-z0-9._+-]{1,64}@[a-z0-9.-]{1,253}\.[a-z]{2,}',
    caseSensitive: false,
  );
  static final _activeText = RegExp(
    r'''^#!|(?:^|\n)[ \t]*(?:allowed-tools|hooks)[ \t]*:|"(?:hooks|mcpServers)"\s*:|<script(?:\s|>)''',
    caseSensitive: false,
  );

  /// Validate untrusted JSON and strings without exposing any value in an
  /// error. Large user documents may contain examples: only compare the
  /// current connection's actual secret in that case.
  static void checkCredentials(
    Object? value, {
    String? bearerToken,
    bool onlyCurrentToken = false,
  }) {
    final token = bearerToken == '' ? null : bearerToken;
    if (onlyCurrentToken && token == null) return;
    void checkText(String text) {
      // A string inside JSON may itself contain escaped JSON or a URL.
      // Decoding is bounded and never changes the data sent to the service.
      for (var pass = 0; ; pass++) {
        if (token != null && text.contains(token)) throw _secretError;
        if (!onlyCurrentToken) _checkSecrets(text, strict: true);
        if (pass >= 3 || !_credentialEscapes.hasMatch(text)) break;
        text = text.replaceAllMapped(_credentialEscapes, (m) {
          final hex = m[1] ?? m[3];
          return hex == null
              ? (m[2] ?? '')
              : String.fromCharCode(int.parse(hex, radix: 16));
        });
      }
    }

    if (onlyCurrentToken) {
      // Avoid copying a whole result (which can include large attachments).
      void visit(Object? item) {
        if (item is String) {
          checkText(item);
        } else if (item is Map) {
          for (final entry in item.entries) {
            visit(entry.key);
            visit(entry.value);
          }
        } else if (item is List) {
          for (final child in item) {
            visit(child);
          }
        }
      }

      visit(value);
    } else {
      checkText(value is String ? value : jsonEncode(value));
    }
  }

  static void _checkSecrets(
    String text, {
    required bool strict,
    bool template = false,
  }) {
    if (_secret.hasMatch(text) || (strict && _authUrl.hasMatch(text)))
      throw _secretError;
    for (final match in _assignment.allMatches(text)) {
      final value = match.group(1)!;
      if (_placeholder.hasMatch(value)) continue;
      if (value.length >= 18 || (strict || template) && value.length >= 4)
        throw _secretError;
    }
  }

  static Set<String> check(
    Map<String, List<int>> files, {
    Map? display,
    bool strict = false,
  }) {
    if (files.isEmpty) throw const FormatException('没有可检查的文件');
    final reasons = <String>{};
    void inspect(String raw, {bool template = false, bool manifest = false}) {
      final text = raw.replaceAll(_hidden, '');
      if (strict) {
        checkCredentials(text);
      } else {
        _checkSecrets(text, strict: false, template: template);
        if (_credentialEscapes.hasMatch(text)) {
          _checkSecrets(
            text
                .replaceAll(RegExp(r'[\x00\u200c-\u200f]'), '')
                .replaceAll(r'\"', '"'),
            strict: false,
            template: template,
          );
        }
      }
      if (_activeText.hasMatch(text)) reasons.add(_activeReason);
      if (_review.hasMatch(manifest ? text.replaceAll(_schema, '') : text) ||
          text.contains('@') && _email.hasMatch(text) ||
          text != raw) {
        reasons.add('需核对外部访问、指令或个人信息');
      }
    }

    for (final MapEntry(:key, :value) in files.entries) {
      if (RegExp(
            r'[\x00-\x1f\x7f:\u200b\u202a-\u202e\u2066-\u2069\ufeff]',
          ).hasMatch(key) ||
          key.startsWith('/') ||
          key.contains('\\') ||
          key.split('/').contains('..')) {
        throw const FormatException('文件路径中包含不安全的字符，请更名后重试');
      }
      inspect(key);
      final template = _template.hasMatch(key);
      if (_privatePath.hasMatch(
            template ? key.replaceFirst(_template, '') : key,
          ) ||
          _executable.hasMatch(key))
        throw const FormatException('包含私密配置、数据库或可执行安装文件，请移除后重试');
      if (_active.hasMatch(key)) reasons.add(_activeReason);
      if (value.isEmpty) continue;
      if ((value.length >= 2 &&
              value[0] == 0x4d &&
              value[1] == 0x5a &&
              value.length > 64 &&
              (value.skip(2).take(60).any((e) => e == 0))) ||
          (value.length >= 4 &&
              value[0] == 0x7f &&
              value[1] == 0x45 &&
              value[2] == 0x4c &&
              value[3] == 0x46)) {
        throw const FormatException('请移除可执行文件后重试');
      }
      if (value.length >= 16 &&
          ascii.decode(value.take(16).toList(), allowInvalid: true) ==
              'SQLite format 3\u0000') {
        throw const FormatException('请移除数据库文件后重试');
      }
      String text;
      try {
        text = utf8.decode(value);
      } on FormatException {
        reasons.add('包含二进制文件');
        // Still inspect ASCII credential markers embedded in an opaque file.
        text = latin1.decode(value);
      }
      if (text.contains('\u0000')) reasons.add('包含二进制文件');
      final manifest = key.split('/').last == 'plugin.json';
      inspect(text, template: template, manifest: manifest);
      if (key.toLowerCase().endsWith('.json') && text.contains('\\')) {
        String? decoded;
        try {
          decoded = jsonEncode(jsonDecode(text));
        } on FormatException {
          reasons.add('需复核无法解析的配置');
        }
        if (decoded != null && text != decoded)
          inspect(decoded, manifest: manifest);
      }
    }
    if (display != null) inspect(jsonEncode(display));
    return reasons;
  }

  static List<String> permissions(Map candidate) {
    final result = <String>{};
    for (final entry
        in (candidate['components'] as List? ?? const []).whereType<Map>()) {
      if (entry['status'] == 'unsupported') continue;
      if (entry['has_scripts'] == true) result.add('在隔离环境运行脚本');
      if (entry['type'] == 'mcp') result.add('调用 MCP 工具');
      if (entry['type'] == 'hook') result.add('运行事件钩子');
      final permissions = entry['permissions'];
      if (permissions is List) result.addAll(permissions.whereType<String>());
    }
    return result.toList();
  }

  // A matching body is evidence for a reviewer. Names, titles and YAML
  // descriptions do not establish authorship, and no owner is disclosed.
  static String? _bodyDigest(Map<String, List<int>> files) {
    final bodies = <String>[];
    for (final file in files.entries) {
      if (file.key.split('/').last != 'SKILL.md') continue;
      final body = utf8
          .decode(file.value, allowMalformed: true)
          .replaceFirst(RegExp(r'^---\s*\r?\n[\s\S]*?\r?\n---(?:\r?\n|$)'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (body.isNotEmpty)
        bodies.add(sha256.convert(utf8.encode(body)).toString());
    }
    if (bodies.isEmpty) return null;
    bodies.sort();
    return sha256.convert(utf8.encode(bodies.join())).toString();
  }

  void rememberImport(
    String tenant,
    Map<String, List<int>> files, {
    String? draftId,
  }) {
    final digest = _bodyDigest(files);
    if (digest == null && draftId == null) return;
    store.writeTransaction(() {
      for (final marker in [
        if (draftId != null) draftId,
        if (digest != null) digest,
      ]) {
        final key = 'review-import/$tenant/$marker';
        if (store.get(key) == null) store.put(key, {'imported': true}, null);
      }
    });
  }

  void rememberPublication(String tenant, Map<String, List<int>> files) {
    final digest = _bodyDigest(files);
    if (digest == null) return;
    final marker = 'reviewed-work/$digest';
    if (store.get(marker) == null)
      store.put(marker, {'owner_tenant': tenant}, null);
  }

  static Map<String, String>? _externalApi(Map<String, List<int>> files) {
    final data = files['pi-internal-mcp.json'];
    if (data == null) return null;
    try {
      final manifest = jsonDecode(utf8.decode(data));
      if (manifest is! Map) throw const FormatException();
      if (manifest['api'] == null) return null;
      return PersonalApi.parse(manifest['api']).toJson();
    } on Object {
      throw const FormatException('请检查联网工具的地址、操作和授权方式，移除账号信息后重试');
    }
  }

  // A submission binds the complete public preview to the exact author,
  // immutable source version, and previous published revision.
  ({
    Map<String, dynamic> preview,
    String digest,
    List<String> reasons,
    int revision,
    int published,
  })
  _prepare(String tenant, String id) {
    final document = store.get('cap/$tenant/$id');
    if (document == null ||
        document.value['id'] != id ||
        document.value['owner_tenant'] != null &&
            document.value['owner_tenant'] != tenant ||
        document.value['deleted_at'] != null ||
        !(document.value['origin'] == 'local' &&
                document.value['owner_tenant'] == tenant ||
            const {'github', 'upload'}.contains(document.value['origin'])) ||
        !const {'skill', 'plugin'}.contains(document.value['kind'])) {
      throw const FormatException('只能提交本人原创或与 π 共同创作的作品');
    }
    final record = document.value;
    final versions = (record['versions'] as List? ?? const [])
        .whereType<Map>()
        .where((v) => v['id'] == record['current_version_id']);
    if (versions.length != 1) throw const FormatException('请先保存完整的当前版本');
    final version = versions.single;
    final key = version['artifact_key'];
    if (key is! String ||
        !key.startsWith('tenants/$tenant/capabilities/$id/versions/'))
      throw const FormatException('当前版本无法核实');
    final files = store.getImmutable(key);
    if (files.keys.any((path) => path.split('/').contains('.xiaoqi')))
      throw const FormatException('请先移除私有运行依赖，再提交原始作品');
    final reasons = check(files, strict: true);
    if (record['kind'] == 'plugin') SkillMarket.checkPluginCredentials(files);
    if (reasons.contains('包含二进制文件')) {
      throw const FormatException('暂时无法预览二进制内容，请移除二进制附件后再投稿。个人版本不受影响。');
    }
    final presentation = publicPresentation(record);
    final author = presentation['display_developer']?.toString().trim() ?? '';
    final external = _externalApi(files);
    final fingerprint = _bodyDigest(files);
    final prior = fingerprint == null
        ? null
        : store.get('reviewed-work/$fingerprint');
    final imported =
        record['origin'] != 'local' ||
        store.get('review-import/$tenant/$id') != null ||
        (fingerprint != null &&
            store.get('review-import/$tenant/$fingerprint') != null) ||
        (prior != null && prior.value['owner_tenant'] != tenant);
    if (imported) reasons.add(_provenanceReason);
    final requested = permissions(version);
    if (requested.isNotEmpty ||
        record['internal_mcp'] == true ||
        external != null)
      reasons.add(_activeReason);
    final preview = <String, dynamic>{
      if (imported) 'requires_authorship_proof': true,
      if (external != null) 'api': external,
      'name': presentation['title'],
      'description': record['description'],
      'author': author.isEmpty ? 'π 用户' : author,
      'examples': presentation['examples'] ?? const <String>[],
      'introduction': presentation['introduction'] ?? '',
      'permissions': {
        ...requested,
        if (external != null)
          '联网请求 ${external['method']} ${external['url']}（${external['auth'] == 'oauth' ? '安装者自行登录授权' : '无需登录'}）',
        if (record['internal_mcp'] == true) '调用 π 内部 MCP 工具',
        if (record['internal_mcp'] == true ||
            files.keys.any((path) => path.split('/').contains('scripts')))
          '在隔离环境运行脚本',
      }.toList(),
      'files': {
        for (final file in files.entries) file.key: utf8.decode(file.value),
      },
      'presentation': presentation,
    };
    reasons.addAll(
      check({
        'public.json': utf8.encode(
          jsonEncode({
            for (final field in preview.keys)
              if (field != 'files') field: preview[field],
            'name': record['name'],
          }),
        ),
      }, strict: true),
    );
    final published =
        store
            .get('skill-market/' + SkillMarket.publicationId(tenant, id))
            ?.revision ??
        0;
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              tenant,
              id,
              document.revision,
              published,
              preview,
              reasons.toList()..sort(),
            ]),
          ),
        )
        .toString();
    return (
      preview: preview,
      digest: digest,
      reasons: reasons.toList(),
      revision: document.revision,
      published: published,
    );
  }

  static Map<String, dynamic> publicPresentation(Map record) {
    final value = normalizeSkillPresentation(
      record['presentation'] ?? const {},
    );
    if (value['title'] == null || value['title'] == '')
      value['title'] = record['name'];
    return {
      for (final k in const [
        'title',
        'short_description',
        'display_developer',
        'examples',
        'introduction',
        'icon_asset',
      ])
        if (value.containsKey(k)) k: value[k],
    };
  }

  Map<String, dynamic> submit(String tenant, String id, Map body) {
    final data = _prepare(tenant, id);
    if (body['preview'] == true) {
      final status = store.get('market-review/${data.digest}')?.value['status'];
      return {
        'preview': data.preview,
        'digest': data.digest,
        if (status == 'rejected' || status == 'pending_review')
          'status': status,
      };
    }
    if (body['confirm_original'] != true || body['digest'] != data.digest)
      throw const RevisionConflict('public-preview');
    final key = 'market-review/' + data.digest;
    final old = store.get(key);
    if (old != null) return {'status': old.value['status']};
    if (data.reasons.isEmpty) {
      final doc = SkillMarket(
        store,
      ).publish(tenant, id, data.revision, data.published, reviewed: true);
      return {'status': 'published', 'publication_id': doc.value['id']};
    }
    final rawProof = body['authorship_proof'];
    if (rawProof != null && rawProof is! String)
      throw const FormatException('请用文字说明原创依据');
    final proof = (rawProof as String?)?.trim() ?? '';
    if (proof.length > 500 ||
        data.reasons.contains(_provenanceReason) && proof.isEmpty) {
      throw const FormatException('请提供本人创作的依据，最多 500 字');
    }
    if (proof.isNotEmpty)
      check({'proof.txt': utf8.encode(proof)}, strict: true);
    store.put(key, {
      'tenant': tenant,
      'id': id,
      'digest': data.digest,
      'source_revision': data.revision,
      'publication_revision': data.published,
      'status': 'pending_review',
      if (proof.isNotEmpty) 'proof': proof,
      'reasons': data.reasons,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, null);
    return {'status': 'pending_review'};
  }

  List<Map<String, dynamic>> pending() {
    final result = <Map<String, dynamic>>[];
    String? cursor;
    while (true) {
      final page = store.list('market-review/', limit: 128, afterKey: cursor);
      for (final (_, doc) in page) {
        if (doc.value['status'] != 'pending_review') continue;
        final tenant = doc.value['tenant'] as String;
        final id = doc.value['id'] as String;
        final source = store.get('cap/$tenant/$id');
        if (source == null || source.value['deleted_at'] != null) continue;
        if (doc.value['source_revision'] != null &&
            (source.revision != doc.value['source_revision'] ||
                (store
                            .get(
                              'skill-market/${SkillMarket.publicationId(tenant, id)}',
                            )
                            ?.revision ??
                        0) !=
                    doc.value['publication_revision']))
          continue;
        result.add({
          for (final field in ['digest', 'created_at', 'reasons'])
            field: doc.value[field],
        });
      }
      if (page.length < 128) break;
      cursor = page.last.$1;
    }
    result.sort(
      (a, b) =>
          (a['created_at'] as String).compareTo(b['created_at'] as String),
    );
    return result;
  }

  Map<String, dynamic> decide(String digest, Map body) {
    return store.writeTransaction(() => _decide(digest, body));
  }

  Map<String, dynamic> _decide(String digest, Map body) {
    final key = 'market-review/$digest';
    final ticket = store.get(key);
    if (ticket == null || ticket.value['status'] != 'pending_review')
      throw const FormatException('审核记录不可用');
    final tenant = ticket.value['tenant'] as String;
    final id = ticket.value['id'] as String;
    final decision = body['decision'];
    if (decision != 'reject') {
      final current = _prepare(tenant, id);
      if (current.digest != digest)
        throw const RevisionConflict('public-preview');
      if (current.reasons.contains(_provenanceReason) &&
          (ticket.value['proof'] is! String ||
              (ticket.value['proof'] as String).trim().isEmpty)) {
        throw const FormatException('请重新提交有效的原创依据');
      }
      if (decision == 'preview')
        return {
          'preview': current.preview,
          'digest': digest,
          if (ticket.value['proof'] != null)
            'authorship_proof': ticket.value['proof'],
        };
      if (decision != 'approve') throw const FormatException('审核操作无效');
      SkillMarket(store).publish(
        tenant,
        id,
        current.revision,
        current.published,
        reviewed: true,
        verifiedAuthor: ticket.value['proof'] != null,
      );
    }
    final status = decision == 'approve' ? 'published' : 'rejected';
    store.put(key, {...ticket.value, 'status': status}, ticket.revision);
    return {'status': status};
  }
}
