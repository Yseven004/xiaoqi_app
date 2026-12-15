import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_remote_transport.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

const _resource = 'https://tools.example/mcp';
const _issuer = 'https://login.example/tenant';
const _input = {'name': 'Reader', 'url': _resource};
const _tools = [
  {'name': 'read_file'},
];
const _protected = {
  'resource': _resource,
  'authorization_servers': [_issuer],
  'scopes_supported': ['files:read', 'files:write'],
};
const _authorization = {
  'issuer': _issuer,
  'authorization_endpoint': 'https://login.example/authorize',
  'token_endpoint': 'https://login.example/token',
  'code_challenge_methods_supported': ['S256'],
  'protected_resources': [_resource],
  'client_id_metadata_document_supported': true,
  'authorization_response_iss_parameter_supported': true,
};
const _catalog = {
  ..._input,
  'id': 'reader',
  'description': 'Read files',
  'auth_methods': ['oauth', 'bearer'],
  'oauth_issuer': _issuer,
  'require_issuer': true,
  'scopes': ['files:read'],
};

class _CatalogService extends McpConnectionService {
  _CatalogService(super.store, this.entry, {required super.oauthTransport})
    : super(
        publicHost: 'app.example',
        pepper: 'test-pepper-' * 4,
        discoverTools: (_) async => _tools,
      );

  McpCatalogEntry entry;

  @override
  List<McpCatalogEntry> catalog() => [entry];
}

Matcher _failure(String code) =>
    throwsA(isA<McpConnectionError>().having((e) => e.code, 'code', code));

Future<Map<String, String>> _login(McpConnectionService mcp, String id) async {
  final result = await mcp.startLogin('alice', id);
  return Uri.parse(result['auth_url'] as String).queryParameters;
}

void main() {
  late Directory root;
  late CloudStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('pi-generic-mcp-');
    store = CloudStore(root: root.path);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });

  test(
    'unknown provider uses the challenge, a separate issuer, OIDC and client metadata',
    () async {
      final forms = <Map<String, String>>[];
      final requests = <String>[];
      var registrations = 0;
      final mcp = McpConnectionService(
        store,
        publicHost: 'app.example',
        pepper: 'test-pepper-' * 4,
        discoverTools: (connection) async {
          if (connection.bearerToken == null) {
            throw McpAuthDenied(
              401,
              'Bearer resource_metadata="https://tools.example/auth", scope="files:read"',
            );
          }
          return _tools;
        },
        oauthTransport: (uri, {form, registration}) async {
          requests.add(uri.toString());
          if (registration != null) registrations++;
          if (form != null) forms.add(form);
          switch (uri.toString()) {
            case 'https://tools.example/auth':
              return {
                ..._protected,
                'authorization_servers': [
                  'https://unsupported.example',
                  _issuer,
                ],
              };
            case 'https://unsupported.example/.well-known/oauth-authorization-server':
              return {
                ..._authorization,
                'issuer': 'https://unsupported.example',
                'code_challenge_methods_supported': 'S256',
              };
            case '$_issuer/.well-known/openid-configuration':
              return {
                ..._authorization,
                'registration_endpoint': 'https://login.example/dcr',
              };
            case 'https://login.example/token':
              return {
                'access_token': 'test-access-${forms.length}',
                'refresh_token': 'test-refresh',
                'expires_in': 3600,
              };
            default:
              throw const McpMetadataNotFound();
          }
        },
      );
      final preview = await mcp.testDraft('alice', _input);
      expect(preview['auth_methods'], ['oauth']);
      expect(preview['oauth_hint'], isA<String>());
      expect(mcp.list('alice'), isEmpty);
      expect(
        requests,
        contains(
          'https://login.example/.well-known/oauth-authorization-server/tenant',
        ),
      );
      expect(forms, isEmpty);
      final draft = {
        ..._input,
        'auth_mode': 'oauth',
        'resource_metadata': preview['resource_metadata'],
        'oauth_hint': preview['oauth_hint'],
        'scope': 'files:write',
      };
      await expectLater(mcp.save('bob', draft), throwsFormatException);
      await expectLater(
        mcp.save('alice', {...draft, 'url': 'https://tools.example/other'}),
        throwsFormatException,
      );
      await expectLater(
        mcp.save('alice', {...draft, 'oauth_hint': 'invalid'}),
        throwsFormatException,
      );
      await expectLater(
        mcp.save('alice', {
          ...draft,
          'resource_metadata': 'https://tools.example/other',
        }),
        throwsFormatException,
      );
      final saved = await mcp.save('alice', draft);
      final id = saved['id'] as String;
      expect(saved['has_connected'], isFalse);
      expect(saved, isNot(contains('oauth_hint')));
      for (final badIssuer in [null, 'https://wrong.example']) {
        final query = await _login(mcp, id);
        final error = await mcp.oauthCallback({
          'state': query['state']!,
          'code': 'test-code',
          if (badIssuer != null) 'iss': badIssuer,
        });
        expect(error, contains('不匹配'));
        expect(forms, isEmpty);
        expect(await mcp.discoverable('alice'), isEmpty);
      }
      final started = await mcp.startLogin('alice', id);
      final query = Uri.parse(started['auth_url'] as String).queryParameters;
      expect(started['oauth_attempt_id'], isA<String>());
      expect(started['oauth_attempt_id'], isNot(query['state']));
      expect(mcp.list('alice').single, isNot(contains('oauth_attempt_id')));
      expect(query['client_id'], mcp.oauthClientMetadata()['client_id']);
      expect(query['redirect_uri'], 'https://app.example$mcpOAuthCallbackPath');
      expect(query['resource'], _resource);
      expect(query['scope'], 'files:read');
      expect(query['code_challenge_method'], 'S256');
      expect(registrations, 0);
      final reply = await mcp.oauthCallback({
        'state': query['state']!,
        'code': 'test-code',
        'iss': _issuer,
      });
      expect(reply, contains('status=complete'));
      expect(forms.single['resource'], _resource);
      expect(forms.single['client_id'], query['client_id']);
      expect(forms.single['redirect_uri'], query['redirect_uri']);
      expect(forms.single, isNot(contains('client_secret')));
      expect(mcp.list('alice').single['status'], 'ready');
      expect(
        mcp.list('alice').single['oauth_attempt_id'],
        started['oauth_attempt_id'],
      );
      final next = await mcp.startLogin('alice', id);
      final nextState = Uri.parse(
        next['auth_url'] as String,
      ).queryParameters['state']!;
      expect(next['oauth_attempt_id'], isNot(started['oauth_attempt_id']));
      expect(mcp.cancelLogin('alice', id, nextState), isTrue);
      expect(
        mcp.list('alice').single['oauth_attempt_id'],
        started['oauth_attempt_id'],
      );
      expect(mcp.list('bob'), isEmpty);
      final key = 'mcp/alice/$id';
      final current = store.get(key)!;
      store.put(key, {
        ...current.value,
        'oauth_expires_at': 0,
      }, current.revision);
      expect(
        (await mcp.selected('alice', [id])).single.bearerToken,
        'test-access-2',
      );
      expect(forms.last['resource'], _resource);
      expect(forms.last['grant_type'], 'refresh_token');
      expect(jsonEncode(mcp.list('alice')), isNot(contains('test-refresh')));
      expect(jsonEncode(mcp.list('alice')), isNot(contains('test-access')));
    },
  );

  test(
    'discovery fails closed for unbound or unsupported providers, with an actionable registration error',
    () async {
      final external = Map<String, dynamic>.of(_authorization)
        ..remove('protected_resources');
      var posts = 0;
      for (final invalid in [
        external,
        {
          ..._authorization,
          'protected_resources': ['https://wrong.example/mcp'],
        },
        {..._authorization, 'issuer': 'https://wrong.example'},
        {..._authorization, 'token_endpoint': 'https://wrong.example/token'},
        {
          ..._authorization,
          'code_challenge_methods_supported': ['plain'],
        },
        {
          ..._authorization,
          'grant_types_supported': ['client_credentials'],
        },
        {
          ..._authorization,
          'client_id_metadata_document_supported': false,
          'registration_endpoint': 'https://wrong.example/dcr',
        },
        {..._authorization, 'client_id_metadata_document_supported': false},
      ]) {
        final mcp = McpConnectionService(
          store,
          publicHost: 'app.example',
          discoverTools: (_) async => throw McpAuthDenied(401, 'Bearer'),
          oauthTransport: (uri, {form, registration}) async {
            if (form != null || registration != null) posts++;
            return uri.host == 'tools.example' ? _protected : invalid;
          },
        );
        final missingRegistration =
            invalid['client_id_metadata_document_supported'] == false &&
            invalid['registration_endpoint'] == null;
        await expectLater(
          mcp.testDraft('alice', _input),
          _failure(
            missingRegistration
                ? 'oauth_registration_required'
                : 'oauth_unavailable',
          ),
        );
      }
      expect(posts, 0);
      expect(store.list('mcp-client/'), isEmpty);
      expect(store.list('mcp-oauth/'), isEmpty);
    },
  );

  test(
    'explicit catalog trust permits separate registration, rejects malformed registrations and reuses the valid client',
    () async {
      var response = <String, dynamic>{};
      final registrations = <Map<String, Object?>>[];
      final entry = McpCatalogEntry.fromJson({
        ..._catalog,
        'registration_url': 'https://registration.example/dcr',
      })!;
      final mcp = _CatalogService(
        store,
        entry,
        oauthTransport: (uri, {registration, form}) async {
          if (registration != null) {
            expect(uri.toString(), 'https://registration.example/dcr');
            registrations.add(registration);
            return response;
          }
          if (uri.host == 'tools.example') return _protected;
          return {
            ..._authorization,
            'client_id_metadata_document_supported': false,
            'registration_endpoint': 'https://registration.example/dcr',
            'grant_types_supported': ['authorization_code', 'refresh_token'],
          }..remove('protected_resources');
        },
      );
      final id = (await mcp.install('alice', entry.id))['id'] as String;
      for (final bad in [
        {'client_secret': 'unexpected'},
        {'token_endpoint_auth_method': 'client_secret_basic'},
        {
          'grant_types': ['client_credentials'],
        },
        {
          'redirect_uris': ['https://wrong.example/callback'],
        },
      ]) {
        response = {'client_id': 'bad', ...bad};
        await expectLater(
          _login(mcp, id),
          _failure(
            bad.containsKey('redirect_uris')
                ? 'invalid_redirect_uri'
                : 'oauth_registration_required',
          ),
        );
        expect(store.list('mcp-client/'), isEmpty);
        expect(store.list('mcp-oauth/'), isEmpty);
      }
      response = {'client_id': 'valid'};
      final query = await _login(mcp, id);
      expect(query['scope'], 'files:read');
      expect(query['client_id'], 'valid');
      expect(registrations.last['client_uri'], 'https://app.example/');
      expect(registrations.last['grant_types'], [
        'authorization_code',
        'refresh_token',
      ]);
      expect((await _login(mcp, id))['client_id'], 'valid');
      expect(registrations.length, 5);
      expect(store.list('mcp-client/'), hasLength(1));
    },
  );

  test(
    'pre-registered service binds its client, issuer, resource and scopes on callback and refresh',
    () async {
      final config = {
        ..._catalog,
        'client_id': 'reader-client',
        'client_secret': 'test-secret',
        'requires_client_secret': true,
        'authorize_url': '$_issuer/authorize',
        'token_url': '$_issuer/token',
        'scopes': ['files:read', 'files:list'],
      };
      final entry = McpCatalogEntry.fromJson(config)!;
      expect(entry.toCatalog()['auth_methods'], ['oauth', 'bearer']);
      expect(jsonEncode(entry.toCatalog()), isNot(contains('test-secret')));
      final forms = <Map<String, String>>[];
      final mcp = _CatalogService(
        store,
        entry,
        oauthTransport: (uri, {registration, form}) async {
          expect(uri.toString(), '$_issuer/token');
          forms.add(form!);
          return {
            'access_token': 'test-access',
            'expires_in': 3600,
            'refresh_token': 'test-refresh',
            if (forms.length == 2) 'scope': 'files:list files:read',
            if (forms.length > 2) 'scope': 'files:write',
          };
        },
      );
      final id = (await mcp.install('alice', entry.id))['id'] as String;
      Future<String> callback(Map<String, String> query) => mcp.oauthCallback({
        'state': query['state']!,
        'iss': _issuer,
        'code': 'test',
      });
      final first = await _login(mcp, id);
      expect(first['scope'], 'files:read files:list');
      expect(first['resource'], _resource);
      mcp.entry = McpCatalogEntry.fromJson(
        {...config}..remove('client_secret'),
      )!;
      expect(await callback(first), isNot(contains('status=complete')));
      expect(forms, isEmpty);
      mcp.entry = entry;
      expect(
        await callback(await _login(mcp, id)),
        contains('status=complete'),
      );
      void expire() {
        final key = 'mcp/alice/$id';
        final current = store.get(key)!;
        store.put(key, {
          ...current.value,
          'oauth_expires_at': 0,
        }, current.revision);
      }

      expire();
      expect(await mcp.selected('alice', [id]), hasLength(1));
      expect(forms, hasLength(2));
      for (final form in forms) {
        expect(form['client_secret'], 'test-secret');
        expect(form['resource'], _resource);
      }
      expire();
      await expectLater(mcp.selected('alice', [id]), _failure('invalid_token'));
      expect(mcp.list('alice').single['status'], 'needs_login');
      expect(mcp.list('alice').single['has_connected'], isTrue);
      expect(mcp.list('alice').single['has_bearer_token'], isFalse);
    },
  );

  test(
    'direct connection requires tools, ignores cancelled duplicate and upgrades to PAT in place',
    () async {
      var needsToken = false;
      final mcp = McpConnectionService(
        store,
        pepper: 'test-pepper-' * 4,
        discoverTools: (connection) async {
          if (needsToken && connection.bearerToken != 'fixture-pat') {
            throw McpAuthDenied(401, 'Bearer');
          }
          return _tools;
        },
        oauthTransport: (uri, {registration, form}) async =>
            throw const McpMetadataNotFound(),
      );
      final saved = await mcp.save('alice', {..._input, 'auth_mode': 'none'});
      final id = saved['id'] as String;
      expect(saved['status'], 'connecting');
      expect(await mcp.discoverable('alice'), isEmpty);
      await mcp.test('alice', id);
      final duplicate = await mcp.save('alice', {
        ..._input,
        'auth_mode': 'oauth',
      });
      expect((await mcp.discoverable('alice')).single.id, id);
      mcp.delete('alice', duplicate['id'] as String);
      needsToken = true;
      final key = 'mcp/alice/$id';
      final old = store.get(key)!;
      store.put(key, {...old.value}..remove('auth_mode'), old.revision);
      await expectLater(mcp.test('alice', id), _failure('auth_required'));
      expect(mcp.list('alice').single['has_connected'], isTrue);
      expect(await mcp.discoverable('alice'), isEmpty);
      expect((await mcp.testDraft('alice', _input))['auth_methods'], [
        'bearer',
      ]);
      final restored = await mcp.save('alice', {
        ..._input,
        'auth_mode': 'bearer',
        'bearer_token': 'fixture-pat',
        'revision': mcp.list('alice').single['revision'],
        'id': id,
      });
      expect(restored['status'], 'ready');
      expect((await mcp.discoverable('alice')).single.id, id);
      await mcp.save('alice', {
        ..._input,
        'auth_mode': 'bearer',
        'bearer_token': 'fixture-pat',
      });
      expect(await mcp.discoverable('alice'), isEmpty);
    },
  );
}
