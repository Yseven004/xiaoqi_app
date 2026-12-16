import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:xiaoqi_genkit_server/src/agent_documents.dart';

/// Local, offline preview. No business routers, credentials or account data.
Future<void> main() async {
  final server = await io.serve(
    (Request req) {
      if (!req.url.path.startsWith('docs/')) return Response.notFound('');
      return agentDocumentResponse(req.url.path.substring(5));
    },
    InternetAddress.loopbackIPv4,
    0,
  );
  stdout.writeln('http://127.0.0.1:${server.port}/docs/');
  await stdin.first;
  await server.close(force: true);
}
