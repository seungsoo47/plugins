// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_tizen/google_sign_in_tizen.dart';
import 'package:google_sign_in_tizen_example/credentials.dart' as credentials;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';

const String _driveScope = 'https://www.googleapis.com/auth/drive.file';
const String _youtubeScope = 'https://www.googleapis.com/auth/youtube.readonly';
const String _disallowedScope = 'https://www.googleapis.com/auth/contacts.readonly';

/// A fake Google OAuth server that immediately grants every allowed scope.
class _FakeAuthServer {
  /// The scopes of each device authorization request.
  final List<Set<String>> requests = <Set<String>>[];

  /// The ID of the user who completes the next authorization.
  String userId = '1';

  /// Whether the user denies the next authorization.
  bool denied = false;

  Future<http.Response> handle(http.Request request) async {
    if (request.url.path == '/device/code') {
      final Set<String> scopes = request.bodyFields['scope']!.split(' ').toSet();
      requests.add(scopes);
      if (scopes.contains(_disallowedScope)) {
        return _json(<String, Object>{
          'error': 'invalid_scope',
          'error_description': 'Invalid device flow scope: $_disallowedScope',
        }, 400);
      }
      return _json(<String, Object>{
        'device_code': 'device-code',
        'user_code': 'USER-CODE',
        'verification_url': 'https://www.google.com/device',
        'expires_in': 1800,
        'interval': 0,
      });
    }
    if (denied) {
      return _json(<String, Object>{'error': 'access_denied'}, 400);
    }
    final String payload = base64Url.encode(
      utf8.encode(jsonEncode(<String, String>{'sub': userId, 'email': 'user$userId@example.com'})),
    );
    return _json(<String, Object>{
      'access_token': 'access-token',
      'token_type': 'Bearer',
      'expires_in': 3600,
      'scope': requests.last.join(' '),
      'id_token': 'header.$payload.signature',
    });
  }

  http.Response _json(Map<String, Object> body, [int statusCode = 200]) =>
      http.Response(jsonEncode(body), statusCode);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('Can initialize the plugin', () async {
    GoogleSignInTizen.setCredentials(
      clientId: credentials.clientId,
      clientSecret: credentials.clientSecret,
    );

    final GoogleSignIn signIn = GoogleSignIn.instance;
    expect(signIn, isNotNull);

    await signIn.initialize(clientId: credentials.clientId);
  });

  group('Device Flow scopes', () {
    late _FakeAuthServer server;

    setUp(() {
      GoogleSignInTizen.setCredentials(
        clientId: credentials.clientId,
        clientSecret: credentials.clientSecret,
      );
      server = _FakeAuthServer();
      http.runWithClient(GoogleSignInTizen.register, () => MockClient(server.handle));
    });

    tearDown(() async {
      await GoogleSignIn.instance.signOut();
    });

    Future<void> pumpApp(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(navigatorKey: GoogleSignInTizen.navigatorKey, home: const SizedBox()),
    );

    testWidgets('authenticate requests the hinted scopes', (WidgetTester tester) async {
      await pumpApp(tester);
      final GoogleSignInAccount user = await GoogleSignIn.instance.authenticate(
        scopeHint: <String>[_driveScope],
      );

      expect(server.requests, <Set<String>>[
        <String>{'openid', 'email', 'profile', _driveScope},
      ]);
      expect(
        await user.authorizationClient.authorizationForScopes(<String>[_driveScope]),
        isNotNull,
      );
    });

    testWidgets('authenticate succeeds without hinted scopes that are not allowed', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      final GoogleSignInAccount user = await GoogleSignIn.instance.authenticate(
        scopeHint: <String>[_disallowedScope],
      );

      expect(server.requests, hasLength(2));
      expect(server.requests.last, <String>{'openid', 'email', 'profile'});
      expect(
        await user.authorizationClient.authorizationForScopes(<String>[_disallowedScope]),
        isNull,
      );
    });

    testWidgets('authenticate does not retry when the user denies access', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      server.denied = true;

      await expectLater(
        GoogleSignIn.instance.authenticate(scopeHint: <String>[_driveScope]),
        throwsA(
          isA<GoogleSignInException>().having(
            (GoogleSignInException e) => e.code,
            'code',
            GoogleSignInExceptionCode.canceled,
          ),
        ),
      );
      expect(server.requests, hasLength(1));
    });

    testWidgets('authorizeScopes does not reuse the token of another user', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      final GoogleSignInAccount user = await GoogleSignIn.instance.authenticate();
      server.userId = '2';
      final GoogleSignInAccount otherUser = await GoogleSignIn.instance.authenticate(
        scopeHint: <String>[_driveScope],
      );

      expect(await user.authorizationClient.authorizationForScopes(<String>[_driveScope]), isNull);
      await expectLater(
        user.authorizationClient.authorizeScopes(<String>[_youtubeScope]),
        throwsA(
          isA<GoogleSignInException>().having(
            (GoogleSignInException e) => e.code,
            'code',
            GoogleSignInExceptionCode.userMismatch,
          ),
        ),
      );
      expect(server.requests.last, <String>{'openid', 'email', 'profile', _youtubeScope});
      expect(
        await otherUser.authorizationClient.authorizationForScopes(<String>[_driveScope]),
        isNotNull,
      );
    });

    testWidgets('authorizeScopes keeps the scopes granted before', (WidgetTester tester) async {
      await pumpApp(tester);
      final GoogleSignInAccount user = await GoogleSignIn.instance.authenticate();
      await user.authorizationClient.authorizeScopes(<String>[_driveScope]);
      await user.authorizationClient.authorizeScopes(<String>[_youtubeScope]);

      expect(server.requests, hasLength(3));
      expect(
        await user.authorizationClient.authorizationForScopes(<String>[_driveScope, _youtubeScope]),
        isNotNull,
      );
    });
  });
}
