import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:html/parser.dart' as html;
import 'package:image/image.dart' as image;

class SiteFavicon extends StatelessWidget {
  const SiteFavicon({
    super.key,
    required this.page,
    required this.declaredIcon,
    required this.size,
    required this.fallback,
    this.trailingSpace = 0,
  });

  final Uri page;
  final String declaredIcon;
  final double size;
  final Widget fallback;
  final double trailingSpace;

  @override
  Widget build(BuildContext context) {
    final pending = _findFavicon(page, declaredIcon);
    if (pending == null) return fallback;
    return FutureBuilder<_Favicon?>(
      key: ObjectKey(pending),
      future: pending,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        final icon = snapshot.data;
        if (icon == null) return fallback;
        final image = icon.svg
            ? SvgPicture.memory(
                icon.bytes,
                width: size,
                height: size,
                errorBuilder: (_, _, _) => fallback,
              )
            : Image.memory(
                icon.bytes,
                width: size,
                height: size,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => fallback,
              );
        return Padding(
          padding: EdgeInsets.only(right: trailingSpace),
          child: image,
        );
      },
    );
  }
}

typedef _Favicon = ({Uint8List bytes, bool svg});
typedef _Download = ({Uri uri, Uint8List bytes, String? mimeType});
typedef _CacheEntry = ({DateTime expiresAt, Future<_Favicon?> icon});

final _iconCache = <(String, Uri?), _CacheEntry>{};
final _dnsName = RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)+$');
final _whitespace = RegExp(r'\s+');
const _requestTimeout = Duration(seconds: 3);

Future<_Favicon?>? _findFavicon(Uri page, String declaredIcon) {
  final host = page.host;
  if ((!page.isScheme('http') && !page.isScheme('https')) ||
      page.userInfo.isNotEmpty ||
      !_publicHostname(host) ||
      (page.hasPort && page.port != 443 && page.port != 80)) {
    return null;
  }
  final root = Uri.https(host, '/');
  final provided = page.resolveUri(Uri.tryParse(declaredIcon.trim()) ?? Uri());
  final preferred = declaredIcon.trim().isNotEmpty && _sameSite(provided, root)
      ? provided
      : null;
  final key = (host, preferred);
  final now = DateTime.now();
  final existing = _iconCache.remove(key);
  if (existing != null && now.isBefore(existing.expiresAt)) {
    _iconCache[key] = existing;
    return existing.icon;
  }
  if (_iconCache.length >= 96) _iconCache.remove(_iconCache.keys.first);
  final icon = _discover(root, preferred);
  icon.then((result) {
    if (result != null || !identical(_iconCache[key]?.icon, icon)) return;
    _iconCache[key] = (
      expiresAt: DateTime.now().add(const Duration(seconds: 45)),
      icon: icon,
    );
  });
  _iconCache[key] = (
    expiresAt: now.add(const Duration(minutes: 15)),
    icon: icon,
  );
  return icon;
}

String _withoutWww(String host) =>
    host.startsWith('www.') ? host.substring(4) : host;

bool _publicHostname(String host) =>
    _dnsName.hasMatch(host) &&
    InternetAddress.tryParse(host) == null &&
    !const [
      '.localhost',
      '.local',
      '.internal',
      '.lan',
      '.home.arpa',
    ].any(host.endsWith);

bool _publicHttps(Uri candidate) =>
    candidate.scheme == 'https' &&
    candidate.userInfo.isEmpty &&
    candidate.port == 443 &&
    _publicHostname(candidate.host);

bool _sameSite(Uri candidate, Uri root) =>
    _publicHttps(candidate) &&
    _withoutWww(candidate.host) == _withoutWww(root.host);

Future<_Favicon?> _discover(Uri root, Uri? preferred) async {
  final client = HttpClient()
    ..connectionTimeout = _requestTimeout
    ..connectionFactory = _connectToPublicSite
    ..findProxy = (_) => 'DIRECT';
  try {
    final fetched = <Uri>{};
    Future<_Favicon?> tryIcon(Uri uri, {bool declaredBySite = false}) async {
      // The site's own homepage can select an icon on a public HTTPS CDN.
      // Limit redirects to the declared icon's origin.
      final iconOrigin = declaredBySite ? uri : root;
      if (!_sameSite(uri, iconOrigin) || !fetched.add(uri)) return null;
      try {
        final data = await _read(client, uri, iconOrigin, htmlPage: false);
        if (data == null) return null;
        return await _decodeIcon(data);
      } on Exception {
        return null;
      }
    }

    if (preferred != null) {
      final icon = await tryIcon(preferred);
      if (icon != null) return icon;
    }
    final page = await _read(
      client,
      root,
      root,
      htmlPage: true,
    ).catchError((Object _) => null);
    if (page != null) {
      final document = html.parse(page.bytes);
      final declaredBase = document.head
          ?.querySelector('base[href]')
          ?.attributes['href'];
      final base = Uri.tryParse(declaredBase ?? '');
      final pageBase = base == null ? page.uri : page.uri.resolveUri(base);
      final candidates = document.head
          ?.querySelectorAll('link[rel][href]')
          .where((link) {
            final rel = link.attributes['rel']!.toLowerCase().split(
              _whitespace,
            );
            return rel.contains('icon') || rel.contains('apple-touch-icon');
          })
          .map((link) => Uri.tryParse(link.attributes['href']!))
          .nonNulls
          .map(pageBase.resolveUri)
          .where(_publicHttps)
          .toSet()
          .take(3);
      for (final candidate in candidates ?? const <Uri>[]) {
        final icon = await tryIcon(candidate, declaredBySite: true);
        if (icon != null) return icon;
      }
    }
    return await tryIcon(Uri.https((page?.uri ?? root).host, '/favicon.ico'));
  } on Exception {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<ConnectionTask<Socket>> _connectToPublicSite(
  Uri uri,
  String? proxyHost,
  int? proxyPort,
) async {
  // Pin the connection to an address from the checked lookup. Let TLS verify
  // the original host name against the certificate on that address.
  final addresses = await InternetAddress.lookup(
    uri.host,
  ).timeout(_requestTimeout);
  if (addresses.isEmpty ||
      addresses.any((address) => !_publicAddress(address))) {
    throw const SocketException('Site icon host is not public');
  }
  final address =
      addresses
          .where((value) => value.type == InternetAddressType.IPv4)
          .firstOrNull ??
      addresses.first;
  final task = await Socket.startConnect(address, uri.port);
  final encrypted = task.socket.then(
    (socket) => SecureSocket.secure(socket, host: uri.host),
  );
  return ConnectionTask.fromSocket<Socket>(encrypted, task.cancel);
}

bool _publicAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  final a = bytes[0], b = bytes[1], c = bytes[2];
  if (bytes.length == 4) {
    return !(a == 0 ||
        a == 10 ||
        a == 127 ||
        a >= 224 ||
        (a == 100 && b >= 64 && b <= 127) ||
        (a == 169 && b == 254) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && (b == 168 || b == 0 || b == 2)) ||
        (a == 198 && (b == 18 || b == 19 || b == 51 && c == 100)) ||
        (a == 203 && b == 0 && c == 113));
  }
  // Global unicast only. Exclude tunnelling and documentation ranges.
  return (a & 0xe0) == 0x20 &&
      !(a == 0x20 &&
          (b == 2 ||
              b == 1 &&
                  (c == 0 && bytes[3] == 0 || c == 0x0d && bytes[3] == 0xb8)));
}

Future<_Download?> _read(
  HttpClient client,
  Uri uri,
  Uri root, {
  required bool htmlPage,
}) async {
  const maxBytes = 128 * 1024;
  try {
    return await (() async {
      var target = uri;
      for (var redirect = 0; redirect < 3; redirect++) {
        if (!_sameSite(target, root)) return null;
        final request = await client.getUrl(target);
        request.followRedirects = false;
        request.headers.set(
          HttpHeaders.acceptHeader,
          htmlPage ? 'text/html' : 'image/*',
        );
        final response = await request.close();
        if (response.isRedirect) {
          final location = Uri.tryParse(
            response.headers.value(HttpHeaders.locationHeader) ?? '',
          );
          await response.listen((_) {}).cancel();
          if (location == null || location.toString().isEmpty) return null;
          target = target.resolveUri(location);
          continue;
        }
        final mimeType = response.headers.contentType?.mimeType;
        if (response.statusCode != HttpStatus.ok ||
            (htmlPage && mimeType != null && mimeType != 'text/html') ||
            (!htmlPage && response.contentLength > maxBytes)) {
          await response.listen((_) {}).cancel();
          return null;
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response) {
          final remaining = maxBytes - bytes.length;
          if (chunk.length > remaining) {
            if (!htmlPage) return null;
            bytes.add(chunk.sublist(0, remaining));
            break;
          }
          bytes.add(chunk);
        }
        return (uri: target, bytes: bytes.takeBytes(), mimeType: mimeType);
      }
      return null;
    })().timeout(_requestTimeout);
  } on Exception {
    return null;
  }
}

Future<_Favicon?> _decodeIcon(_Download download) async {
  var bytes = download.bytes;
  if (bytes.isEmpty) return null;
  try {
    final prefix = utf8
        .decode(bytes.take(512).toList(), allowMalformed: true)
        .trimLeft();
    if (download.mimeType == 'image/svg+xml' ||
        download.uri.path.toLowerCase().endsWith('.svg') ||
        prefix.startsWith('<svg') ||
        (prefix.startsWith('<?xml') && prefix.contains('<svg'))) {
      final picture = await vg.loadPicture(SvgBytesLoader(bytes), null);
      picture.picture.dispose();
      return (bytes: bytes, svg: true);
    }
    // ICO decoding is not supplied by every Flutter target.
    if (bytes.length > 4 &&
        bytes[0] == 0 &&
        bytes[1] == 0 &&
        bytes[2] == 1 &&
        bytes[3] == 0) {
      final raster = _icoRaster(bytes);
      if (raster == null) return null;
      bytes = raster;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        return descriptor.width > 512 || descriptor.height > 512
            ? null
            : (bytes: bytes, svg: false);
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  } on Object {
    return null;
  }
}

Uint8List? _icoRaster(Uint8List bytes) {
  if (bytes.length < 22) return null;
  final directory = ByteData.sublistView(bytes);
  final count = directory.getUint16(4, Endian.little);
  final size = directory.getUint32(14, Endian.little);
  final offset = directory.getUint32(18, Endian.little);
  if (count == 0 ||
      offset < 6 + count * 16 ||
      size < 24 ||
      offset + size > bytes.length) {
    return null;
  }
  final frame = Uint8List.sublistView(bytes, offset, offset + size);
  final header = ByteData.sublistView(frame);
  // The standard Flutter descriptor bounds this embedded PNG before decode.
  if (header.getUint32(0) == 0x89504e47) return frame;
  if (frame.length < 40 || header.getUint32(0, Endian.little) != 40) {
    return null;
  }
  final width = header.getInt32(4, Endian.little);
  final doubledHeight = header.getInt32(8, Endian.little).abs();
  final bits = header.getUint16(14, Endian.little);
  if (width < 1 ||
      width > 512 ||
      doubledHeight < 2 ||
      doubledHeight > 1024 ||
      !const {1, 4, 8, 16, 24, 32}.contains(bits) ||
      header.getUint32(32, Endian.little) > 256) {
    return null;
  }
  final decoded = image.decodeIco(bytes, frame: 0);
  return decoded == null ? null : image.encodePng(decoded);
}
