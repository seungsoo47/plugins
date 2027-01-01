// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const String _fixtureHtml = '''
<!doctype html>
<html>
  <head>
    <meta charset="utf-8">
    <meta name="description" content="Fixture description" data-test="meta">
    <meta name="theme-color" content="#123456">
    <title>Fixture title</title>
    <style>
      html, body {
        margin: 0;
        padding: 0;
      }
      #page {
        min-width: 2200px;
        min-height: 2200px;
        padding: 16px;
        box-sizing: border-box;
      }
    </style>
  </head>
  <body>
    <div id="page">
      <h1>Fixture Page</h1>
    </div>
  </body>
</html>
''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late String firstUrl;
  late String secondUrl;
  late String blockedUrl;
  late String echoPostUrl;
  late String slowUrl;
  late String styleUrl;
  late String scriptUrl;
  late String slowScriptUrl;
  late String missingScriptUrl;
  late String iconsUrl;

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(
      server.forEach((HttpRequest request) async {
        request.response.headers.contentType = ContentType.html;
        switch (request.uri.path) {
          case '/first':
            request.response.write(_htmlPage('First page'));
          case '/second':
            request.response.write(_htmlPage('Second page'));
          case '/blocked':
            request.response.write(_htmlPage('Blocked page'));
          case '/echo-post':
            final String body = await utf8.decoder.bind(request).join();
            request.response.write('<html><body><p>$body</p></body></html>');
          case '/slow':
            await Future<void>.delayed(const Duration(seconds: 5));
            request.response.write(_htmlPage('Slow page'));
          case '/style.css':
            request.response.headers.contentType = ContentType('text', 'css');
            request.response.headers.set('Access-Control-Allow-Origin', '*');
            request.response.write('h1 { color: rgb(7, 8, 9); }');
          case '/script.js' || '/slow.js':
            if (request.uri.path == '/slow.js') {
              await Future<void>.delayed(const Duration(seconds: 2));
            }
            request.response.headers.contentType = ContentType(
              'text',
              'javascript',
            );
            request.response.headers.set('Access-Control-Allow-Origin', '*');
            request.response.write("document.body.dataset.injected = 'url';");
          case '/missing.js':
            request.response.statusCode = HttpStatus.notFound;
          case '/favicon.ico':
            request.response.headers.contentType = ContentType(
              'image',
              'x-icon',
            );
          case '/icons/page':
            request.response.write('''
<!doctype html>
<html>
  <head>
    <link rel="stylesheet" href="/style.css">
    <link rel="icon" href="/page.png" sizes="16x16 32x32">
    <link rel="apple-touch-icon" href="touch.png">
    <link rel="manifest" href="site.webmanifest">
  </head>
</html>
''');
          case '/icons/site.webmanifest':
            request.response.headers.contentType = ContentType(
              'application',
              'manifest+json',
            );
            request.response.write(
              '{"icons": [{"src": "app-192x192.png", "sizes": "192x192"}, '
              '{"src": "/any.svg", "sizes": "any"}]}',
            );
          case '/icons/data-urls':
            request.response.write('''
<!doctype html>
<html>
  <head>
    <link rel="icon" href="data:image/svg+xml;utf8,<svg/>">
    <link rel="manifest" href="data:application/json,{}">
  </head>
</html>
''');
          case '/manifest.json':
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              '{"icons": [{"src": "http://host:invalid/"}, {"src": "ok.png"}]}',
            );
          case '/page.png' || '/icons/touch.png' || '/ok.png':
            request.response.statusCode = HttpStatus.notFound;
          default:
            fail('unexpected request: ${request.method} ${request.uri}');
        }
        await request.response.close();
      }),
    );
    final String baseUrl = 'http://${server.address.address}:${server.port}';
    firstUrl = '$baseUrl/first';
    secondUrl = '$baseUrl/second';
    blockedUrl = '$baseUrl/blocked';
    echoPostUrl = '$baseUrl/echo-post';
    slowUrl = '$baseUrl/slow';
    styleUrl = '$baseUrl/style.css';
    scriptUrl = '$baseUrl/script.js';
    slowScriptUrl = '$baseUrl/slow.js';
    missingScriptUrl = '$baseUrl/missing.js';
    iconsUrl = '$baseUrl/icons/page';
  });

  tearDownAll(() => server.close(force: true));

  testWidgets('load callbacks and navigation controls', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    final StreamController<int> progressValues =
        StreamController<int>.broadcast();
    final StreamController<String> consoleMessages =
        StreamController<String>.broadcast();
    final StreamController<String> navigationActions =
        StreamController<String>.broadcast();
    final StreamController<String> visitedUrls =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);
    addTearDown(progressValues.close);
    addTearDown(consoleMessages.close);
    addTearDown(navigationActions.close);
    addTearDown(visitedUrls.close);

    final Future<String> firstLoad = _waitForValue(loadStops.stream, firstUrl);
    final Future<int> initialProgress = progressValues.stream
        .firstWhere((int progress) => progress == 100)
        .timeout(const Duration(seconds: 10));
    final Future<String> consoleMessage = _waitForValue(
      consoleMessages.stream,
      'First page ready',
    );

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      initialSettings: InAppWebViewSettings(useShouldOverrideUrlLoading: true),
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
      onProgressChanged: (_, int progress) {
        progressValues.add(progress);
      },
      onConsoleMessage: (_, ConsoleMessage message) {
        consoleMessages.add(message.message);
      },
      onUpdateVisitedHistory: (_, WebUri? url, __) {
        if (url != null) {
          visitedUrls.add(url.toString());
        }
      },
      shouldOverrideUrlLoading: (_, NavigationAction action) async {
        final String? url = action.request.url?.toString();
        if (url != null) {
          navigationActions.add(url);
        }
        return url == blockedUrl
            ? NavigationActionPolicy.CANCEL
            : NavigationActionPolicy.ALLOW;
      },
    );

    expect(await firstLoad, firstUrl);
    expect(await initialProgress, 100);
    expect(await consoleMessage, 'First page ready');
    expect((await controller.getUrl()).toString(), firstUrl);
    expect(await controller.getTitle(), 'First page');

    final Future<String> secondNavigation = _waitForValue(
      navigationActions.stream,
      secondUrl,
    );
    final Future<String> secondLoad = _waitForValue(
      loadStops.stream,
      secondUrl,
    );
    final Future<String> secondVisited = _waitForValue(
      visitedUrls.stream,
      secondUrl,
    );

    await controller.evaluateJavascript(
      source: "document.getElementById('second-link').click();",
    );

    expect(await secondNavigation, secondUrl);
    expect(await secondLoad, secondUrl);
    expect(await secondVisited, secondUrl);
    expect(await controller.getTitle(), 'Second page');
    expect(await controller.canGoBack(), isTrue);

    final Future<String> firstReloaded = _waitForValue(
      loadStops.stream,
      firstUrl,
    );
    await controller.goBack();
    expect(await firstReloaded, firstUrl);
    expect((await controller.getUrl()).toString(), firstUrl);

    final Future<String> blockedNavigation = _waitForValue(
      navigationActions.stream,
      blockedUrl,
    );
    final Future<String> blockedLoad = _waitForValue(
      loadStops.stream,
      blockedUrl,
      timeout: const Duration(seconds: 1),
    );
    await controller.evaluateJavascript(
      source: "document.getElementById('blocked-link').click();",
    );
    expect(await blockedNavigation, blockedUrl);
    await expectLater(blockedLoad, throwsA(isA<TimeoutException>()));
    expect((await controller.getUrl()).toString(), firstUrl);
  });

  testWidgets('loadData and evaluate JavaScript', (WidgetTester tester) async {
    final InAppWebViewController controller = await _pumpWebView(tester);

    await _loadFixture(controller);

    expect(await InAppWebViewController.getDefaultUserAgent(), isNotEmpty);
    expect(await InAppWebViewController.handlesURLScheme('https'), isTrue);
    expect(
      await InAppWebViewController.handlesURLScheme('custom-scheme'),
      isFalse,
    );
    expect(await controller.getTitle(), 'Fixture title');
    expect(
      await controller.evaluateJavascript(
        source: "document.querySelector('h1').textContent",
      ),
      'Fixture Page',
    );
  });

  testWidgets('getHtml, getMetaTags, and getMetaThemeColor read the page', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);

    await _loadFixture(controller);

    final String? html = await controller.getHtml();
    expect(html, startsWith('<html'));
    expect(html, contains('<h1>Fixture Page</h1>'));

    final MetaTag description = (await controller.getMetaTags()).firstWhere(
      (MetaTag metaTag) => metaTag.name == 'description',
    );
    expect(description.content, 'Fixture description');
    expect(description.attrs, hasLength(1));
    expect(description.attrs!.first.name, 'data-test');
    expect(description.attrs!.first.value, 'meta');

    expect(await controller.getMetaThemeColor(), const Color(0xff123456));
  });

  testWidgets('getFavicons returns link, favicon.ico, and manifest icons', (
    WidgetTester tester,
  ) async {
    final Uri page = Uri.parse(iconsUrl);
    expect(await _loadAndGetFavicons(tester, iconsUrl), <_Icon>[
      ('${page.resolve('/page.png')}', 'icon', 16, 16),
      ('${page.resolve('/page.png')}', 'icon', 32, 32),
      ('${page.resolve('touch.png')}', 'apple-touch-icon', null, null),
      ('${page.resolve('/favicon.ico')}', 'shortcut icon', null, null),
      ('${page.resolve('app-192x192.png')}', 'app', 192, 192),
      ('${page.resolve('/any.svg')}', 'any', null, null),
    ]);
  });

  testWidgets('getFavicons keeps other icons when a manifest is unreadable', (
    WidgetTester tester,
  ) async {
    final Uri page = Uri.parse(iconsUrl).resolve('data-urls');
    final List<_Icon> icons = await _loadAndGetFavicons(tester, '$page');
    expect(icons, hasLength(2));
    expect(icons.first.$1, startsWith('data:image/svg+xml'));
    expect(icons.last.$1, '${page.resolve('/favicon.ico')}');
  });

  testWidgets('getFavicons skips invalid icons in the default manifest', (
    WidgetTester tester,
  ) async {
    final Uri page = Uri.parse(firstUrl);
    expect(await _loadAndGetFavicons(tester, firstUrl), <_Icon>[
      ('${page.resolve('/favicon.ico')}', 'shortcut icon', null, null),
      ('${page.resolve('/ok.png')}', null, null, null),
    ]);
  });

  testWidgets('injectJavascriptFileFromAsset runs the script', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    expect(
      await controller.injectJavascriptFileFromAsset(
        assetFilePath: 'assets/test_assets/inject_test.js',
      ),
      'asset',
    );
    expect(
      await controller.evaluateJavascript(
        source: 'document.body.dataset.injected',
      ),
      'asset',
    );
  });

  testWidgets('injectJavascriptFileFromUrl runs the script, then onLoad', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    final Completer<String> result = Completer<String>();
    await controller.injectJavascriptFileFromUrl(
      urlFile: WebUri(scriptUrl),
      scriptHtmlTagAttributes: ScriptHtmlTagAttributes(
        id: "injected'script",
        crossOrigin: CrossOrigin.ANONYMOUS,
        referrerPolicy: ReferrerPolicy.NO_REFERRER,
        onLoad: () => result.complete('load'),
        onError: () => result.complete('error'),
      ),
    );

    expect(await result.future.timeout(const Duration(seconds: 10)), 'load');
    expect(
      await controller.evaluateJavascript(
        source: '''
(function() {
  var script = document.getElementById("injected'script");
  return [script.type, script.crossOrigin, script.referrerPolicy,
      document.body.dataset.injected];
})();
''',
      ),
      <String>['text/javascript', 'anonymous', 'no-referrer', 'url'],
    );
  });

  testWidgets('injectJavascriptFileFromUrl calls onError for a missing file', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    final Completer<String> result = Completer<String>();
    await controller.injectJavascriptFileFromUrl(
      urlFile: WebUri(missingScriptUrl),
      scriptHtmlTagAttributes: ScriptHtmlTagAttributes(
        id: 'missing',
        onLoad: () => result.complete('load'),
        onError: () => result.complete('error'),
      ),
    );

    expect(await result.future.timeout(const Duration(seconds: 10)), 'error');
  });

  testWidgets('injectJavascriptFileFromUrl drops callbacks after navigation', (
    WidgetTester tester,
  ) async {
    final Completer<void> firstPageLoaded = Completer<void>();
    final InAppWebViewController controller = await _pumpWebView(
      tester,
      onLoadStop: (_, WebUri? url) {
        if (url.toString() == firstUrl && !firstPageLoaded.isCompleted) {
          firstPageLoaded.complete();
        }
      },
    );
    await _loadFixture(controller);

    final List<String> results = <String>[];
    Future<void> inject(String url) => controller.injectJavascriptFileFromUrl(
      urlFile: WebUri(url),
      scriptHtmlTagAttributes: ScriptHtmlTagAttributes(
        id: 'script',
        onLoad: () => results.add(url),
        onError: () => results.add('error $url'),
      ),
    );
    await inject(slowScriptUrl);
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri(firstUrl)));
    await firstPageLoaded.future.timeout(const Duration(seconds: 10));
    await inject(scriptUrl);
    await Future<void>.delayed(const Duration(seconds: 3));

    expect(results, <String>[scriptUrl]);
  });

  testWidgets('injectJavascriptFileFromUrl drops callbacks after dispose', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    final List<String> results = <String>[];
    await controller.injectJavascriptFileFromUrl(
      urlFile: WebUri(slowScriptUrl),
      scriptHtmlTagAttributes: ScriptHtmlTagAttributes(
        id: 'script',
        onLoad: () => results.add('load'),
        onError: () => results.add('error'),
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await Future<void>.delayed(const Duration(seconds: 3));

    expect(results, isEmpty);
  });

  testWidgets('CSS injection applies styles to the page', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    Future<Object?> headingStyle(String property) async =>
        controller.evaluateJavascript(
          source:
              "getComputedStyle(document.querySelector('h1'))"
              ".getPropertyValue('$property')",
        );

    await controller.injectCSSCode(
      source: 'h1 {\n  color: rgb(1, 2, 3);\n  font-family: "It\'s";\n}',
    );
    expect(await headingStyle('color'), 'rgb(1, 2, 3)');
    expect(await headingStyle('font-family'), contains("It's"));

    await controller.injectCSSFileFromAsset(
      assetFilePath: 'assets/test_assets/inject_test.css',
    );
    expect(await headingStyle('color'), 'rgb(4, 5, 6)');

    await controller.injectCSSFileFromUrl(
      urlFile: WebUri(styleUrl),
      cssLinkHtmlTagAttributes: CSSLinkHtmlTagAttributes(
        id: "injected'link",
        media: 'all',
        crossOrigin: CrossOrigin.ANONYMOUS,
        referrerPolicy: ReferrerPolicy.NO_REFERRER,
      ),
    );
    expect(
      await _waitForCondition(
        () => headingStyle('color'),
        (Object? value) => value == 'rgb(7, 8, 9)',
      ),
      'rgb(7, 8, 9)',
    );
    expect(
      await controller.evaluateJavascript(
        source: '''
(function() {
  var link = document.getElementById("injected'link");
  return [link.rel, link.media, link.crossOrigin, link.referrerPolicy];
})();
''',
      ),
      <String>['stylesheet', 'all', 'anonymous', 'no-referrer'],
    );
  });

  testWidgets('getContentWidth and getContentHeight return the page size', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    await controller.injectCSSCode(source: '#page { height: 3000px; }');

    expect(await controller.getContentWidth(), inInclusiveRange(2200, 2999));
    expect(await controller.getContentHeight(), greaterThanOrEqualTo(3000));
  });

  testWidgets('getSelectedText returns the selection as text', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);
    expect(await controller.getSelectedText(), isEmpty);

    await controller.evaluateJavascript(
      source: '''
var heading = document.querySelector('h1');
heading.textContent = '123';
window.getSelection().selectAllChildren(heading);
''',
    );
    expect(await controller.getSelectedText(), '123');
  });

  testWidgets('isSecureContext reflects the page origin', (
    WidgetTester tester,
  ) async {
    final Completer<void> loaded = Completer<void>();
    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, _) {
        if (!loaded.isCompleted) {
          loaded.complete();
        }
      },
    );
    await loaded.future.timeout(const Duration(seconds: 10));
    expect(await controller.isSecureContext(), isTrue);

    await controller.loadData(
      data: _fixtureHtml,
      baseUrl: WebUri('http://example.com/'),
    );
    await _waitForFixtureDocument(controller);
    expect(await controller.isSecureContext(), isFalse);
  });

  testWidgets('JavaScript dialog callbacks control responses', (
    WidgetTester tester,
  ) async {
    final Completer<String> alertMessage = Completer<String>();
    final InAppWebViewController controller = await _pumpWebView(
      tester,
      onJsAlert: (_, JsAlertRequest request) async {
        alertMessage.complete(request.message);
        return JsAlertResponse(handledByClient: true);
      },
      onJsConfirm: (_, __) async {
        return JsConfirmResponse(handledByClient: true);
      },
      onJsPrompt: (_, __) async {
        return JsPromptResponse(
          action: JsPromptResponseAction.CONFIRM,
          handledByClient: true,
          value: 'from callback',
        );
      },
    );

    await _loadFixture(controller);

    expect(
      await controller.evaluateJavascript(
        source: "alert('alert message'); 'alert complete';",
      ),
      'alert complete',
    );
    expect(
      await alertMessage.future.timeout(const Duration(seconds: 10)),
      'alert message',
    );
    expect(
      await controller.evaluateJavascript(source: "confirm('confirm?')"),
      isFalse,
    );
    expect(
      await controller.evaluateJavascript(source: "prompt('prompt?', 'base')"),
      'from callback',
    );
  });

  testWidgets('deleteAllCookies clears the cookie store', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
    );
    await _waitForValue(loadStops.stream, firstUrl);

    final Object? cookieBefore = await controller.evaluateJavascript(
      source: '''
document.cookie = 'tizen_inappwebview=1; path=/';
document.cookie;
''',
    );
    expect(cookieBefore.toString(), contains('tizen_inappwebview=1'));

    expect(await CookieManager.instance().deleteAllCookies(), isTrue);

    final Future<String> reloaded = _waitForValue(loadStops.stream, firstUrl);
    await controller.reload();
    expect(await reloaded, firstUrl);
    final Object? cookieAfter = await controller.evaluateJavascript(
      source: 'document.cookie',
    );
    expect(cookieAfter.toString(), isNot(contains('tizen_inappwebview=1')));
  });

  testWidgets('getProgress reports 100 once the page finishes loading', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
    );
    await _waitForValue(loadStops.stream, firstUrl);

    expect(await controller.getProgress(), 100);
  });

  testWidgets('reload reloads the currently displayed page', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
    );
    await _waitForValue(loadStops.stream, firstUrl);

    final Future<String> reloaded = loadStops.stream.first.timeout(
      const Duration(seconds: 10),
    );
    await controller.reload();
    expect(await reloaded, firstUrl);
  });

  testWidgets('loadUrl navigates to a new URL', (WidgetTester tester) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
    );
    await _waitForValue(loadStops.stream, firstUrl);

    final Future<String> secondLoad = _waitForValue(
      loadStops.stream,
      secondUrl,
    );
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri(secondUrl)));
    expect(await secondLoad, secondUrl);
    expect((await controller.getUrl()).toString(), secondUrl);
  });

  testWidgets('postUrl and loadUrl submit an HTTP POST request body', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
    );

    final Future<String> firstPost = _waitForValue(
      loadStops.stream,
      echoPostUrl,
    );
    await controller.postUrl(
      url: WebUri(echoPostUrl),
      postData: Uint8List.fromList(utf8.encode('name=postUrl')),
    );
    await firstPost;
    expect(
      await _waitForCondition(
        () => controller.evaluateJavascript(
          source: "document.querySelector('p')?.textContent",
        ),
        (Object? value) => value == 'name=postUrl',
      ),
      'name=postUrl',
    );

    final Future<String> secondPost = loadStops.stream.first.timeout(
      const Duration(seconds: 10),
    );
    await controller.loadUrl(
      urlRequest: URLRequest(
        url: WebUri(echoPostUrl),
        method: 'POST',
        body: Uint8List.fromList(utf8.encode('name=loadUrl')),
        headers: <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
        },
      ),
    );
    expect(await secondPost, echoPostUrl);
    expect(
      await _waitForCondition(
        () => controller.evaluateJavascript(
          source: "document.querySelector('p')?.textContent",
        ),
        (Object? value) => value == 'name=loadUrl',
      ),
      'name=loadUrl',
    );
  });

  testWidgets('loadFile loads a bundled asset file', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
    );

    final Future<String> fileLoaded = loadStops.stream.firstWhere(
      (String url) => url.endsWith('load_file_test.html'),
    );
    await controller.loadFile(
      assetFilePath: 'assets/test_assets/load_file_test.html',
    );
    await fileLoaded.timeout(const Duration(seconds: 10));

    expect(
      await _waitForCondition(
        () => controller.evaluateJavascript(source: "document.title"),
        (Object? value) => value == 'Load file test',
      ),
      'Load file test',
    );
    expect(
      await controller.evaluateJavascript(
        source: "document.querySelector('h1').textContent",
      ),
      'Loaded from asset',
    );
  });

  testWidgets('programmatic scroll updates and reports the scroll position', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    await controller.scrollTo(x: 0, y: 0);

    const int scrollX = 30;
    const int scrollY = 40;
    await controller.scrollTo(x: scrollX, y: scrollY);
    expect(await controller.getScrollX(), scrollX);
    expect(await controller.getScrollY(), scrollY);

    await controller.scrollBy(x: scrollX, y: scrollY);
    expect(await controller.getScrollX(), scrollX * 2);
    expect(await controller.getScrollY(), scrollY * 2);
  });

  testWidgets('onScrollChanged fires when the scroll position changes', (
    WidgetTester tester,
  ) async {
    final Completer<void> scrollChanged = Completer<void>();
    final InAppWebViewController controller = await _pumpWebView(
      tester,
      onScrollChanged: (_, int x, int y) {
        if (x == 50 && y == 60 && !scrollChanged.isCompleted) {
          scrollChanged.complete();
        }
      },
    );
    await _loadFixture(controller);

    await controller.scrollTo(x: 50, y: 60);
    await scrollChanged.future.timeout(const Duration(seconds: 10));
  });

  testWidgets('onTitleChanged fires when document.title changes', (
    WidgetTester tester,
  ) async {
    final Completer<void> titleChanged = Completer<void>();
    final InAppWebViewController controller = await _pumpWebView(
      tester,
      onTitleChanged: (_, String? title) {
        if (title == 'updated title' && !titleChanged.isCompleted) {
          titleChanged.complete();
        }
      },
    );
    await _loadFixture(controller);

    await controller.evaluateJavascript(
      source: "document.title = 'updated title';",
    );
    await titleChanged.future.timeout(const Duration(seconds: 10));
  });

  testWidgets('stopLoading interrupts an in-flight page load', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    await _pumpWebView(
      tester,
      initialUrl: slowUrl,
      onLoadStart: (InAppWebViewController controller, WebUri? url) {
        controller.stopLoading();
      },
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
    );

    final Future<String> slowLoad = _waitForValue(
      loadStops.stream,
      slowUrl,
      timeout: const Duration(seconds: 2),
    );
    await expectLater(slowLoad, throwsA(isA<TimeoutException>()));
  });

  testWidgets('isLoading is true only while a page is loading', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    addTearDown(loadStops.close);

    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, WebUri? url) => loadStops.add(url.toString()),
    );
    await _waitForValue(loadStops.stream, firstUrl);
    expect(await controller.isLoading(), isFalse);

    // No load starts because there is no page to go forward to.
    await controller.goForward();
    expect(await controller.isLoading(), isFalse);

    Future<Object?> waitForLoading(bool expected) => _waitForCondition(
      controller.isLoading,
      (Object? value) => value == expected,
      timeout: const Duration(seconds: 3),
    );

    final Future<String> slowStop = _waitForValue(loadStops.stream, slowUrl);
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri(slowUrl)));
    expect(await waitForLoading(true), isTrue);
    await slowStop;
    expect(await controller.isLoading(), isFalse);

    await controller.evaluateJavascript(source: "location.href = '$slowUrl';");
    expect(await waitForLoading(true), isTrue);
    await controller.stopLoading();
    expect(await waitForLoading(false), isFalse);
  });

  testWidgets('isLoading is false when a load error is reported', (
    WidgetTester tester,
  ) async {
    final Completer<bool> isLoading = Completer<bool>();
    await _pumpWebView(
      tester,
      initialUrl: 'http://this-domain-does-not-exist.invalid/',
      onReceivedError: (InAppWebViewController controller, _, _) {
        if (!isLoading.isCompleted) {
          isLoading.complete(controller.isLoading());
        }
      },
    );
    expect(
      await isLoading.future.timeout(const Duration(seconds: 10)),
      isFalse,
    );
  });

  testWidgets('webStorage reads and writes storage items', (
    WidgetTester tester,
  ) async {
    final Completer<void> loaded = Completer<void>();
    final InAppWebViewController controller = await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, _) {
        if (!loaded.isCompleted) {
          loaded.complete();
        }
      },
    );
    await loaded.future.timeout(const Duration(seconds: 10));

    final LocalStorage localStorage = controller.webStorage.localStorage;
    final SessionStorage sessionStorage = controller.webStorage.sessionStorage;
    for (final Storage storage in <Storage>[localStorage, sessionStorage]) {
      await storage.clear();
      expect(await storage.length(), 0);
      expect(await storage.getItem(key: 'missing'), isNull);

      const String quotedKey = 'a "quoted" key';
      await storage.setItem(key: quotedKey, value: 'line 1\nline 2');
      expect(await storage.length(), 1);
      expect(await storage.key(index: 0), quotedKey);
      expect(await storage.getItem(key: quotedKey), 'line 1\nline 2');

      await storage.setItem(key: '123', value: <String, int>{'a': 1});
      expect(await storage.getItem(key: '123'), <String, int>{'a': 1});
      expect(
        <String, dynamic>{
          for (final WebStorageItem item in await storage.getItems())
            item.key!: item.value,
        },
        <String, String>{quotedKey: 'line 1\nline 2', '123': '{"a":1}'},
      );

      await storage.removeItem(key: quotedKey);
      expect(await storage.length(), 1);
      expect(await storage.key(index: 0), '123');
    }

    await localStorage.clear();
    expect(await localStorage.length(), 0);
    expect(await sessionStorage.length(), 1);
  });

  testWidgets('clearAllCache completes without throwing', (
    WidgetTester tester,
  ) async {
    await expectLater(
      InAppWebViewController.clearAllCache(includeDiskFiles: true),
      completes,
    );
  });

  testWidgets('getZoomScale returns the scale set by zoomBy', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    final double initialScale = (await controller.getZoomScale())!;
    await controller.zoomBy(zoomFactor: 2);
    expect(
      await _waitForCondition(
        controller.getZoomScale,
        (Object? value) => value == initialScale * 2,
      ),
      initialScale * 2,
    );
  });

  testWidgets('canScroll methods reflect the overflow of the page', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);
    expect(await controller.canScrollVertically(), isTrue);
    expect(await controller.canScrollHorizontally(), isTrue);

    await controller.injectCSSCode(
      source: '#page { min-width: 0; width: 100px; }',
    );
    expect(await controller.canScrollVertically(), isTrue);
    expect(await controller.canScrollHorizontally(), isFalse);

    await controller.injectCSSCode(
      source: '#page { min-height: 0; height: 100px; }',
    );
    expect(await controller.canScrollVertically(), isFalse);

    await controller.zoomBy(zoomFactor: 2);
    expect(
      await _waitForCondition(
        controller.canScrollVertically,
        (Object? value) => value == true,
      ),
      isTrue,
    );
    expect(await controller.canScrollHorizontally(), isTrue);
  });

  testWidgets('canScroll methods work on a page without a doctype', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await controller.loadData(
      data: _fixtureHtml.replaceFirst('<!doctype html>', ''),
    );
    await _waitForFixtureDocument(controller);
    expect(await controller.canScrollVertically(), isTrue);
    expect(await controller.canScrollHorizontally(), isTrue);

    await controller.injectCSSCode(
      source: '#page { min-width: 0; min-height: 0; height: 100px; }',
    );
    expect(await controller.canScrollVertically(), isFalse);
    expect(await controller.canScrollHorizontally(), isFalse);
  });

  testWidgets('zoomBy triggers onZoomScaleChanged', (
    WidgetTester tester,
  ) async {
    final Completer<double> zoomRatio = Completer<double>();
    final InAppWebViewController controller = await _pumpWebView(
      tester,
      onZoomScaleChanged: (_, double oldScale, double newScale) {
        if (!zoomRatio.isCompleted) {
          zoomRatio.complete(newScale / oldScale);
        }
      },
    );
    await _loadFixture(controller);

    await controller.zoomBy(zoomFactor: 2);
    expect(await zoomRatio.future.timeout(const Duration(seconds: 10)), 2);
  });

  testWidgets(
    'onReceivedError reports a host lookup failure for an unresolvable URL',
    (WidgetTester tester) async {
      final Completer<WebResourceError> receivedError =
          Completer<WebResourceError>();

      await _pumpWebView(
        tester,
        initialUrl: 'http://this-domain-does-not-exist.invalid/',
        onReceivedError: (_, WebResourceRequest __, WebResourceError error) {
          if (!receivedError.isCompleted) {
            receivedError.complete(error);
          }
        },
      );

      final WebResourceError error = await receivedError.future.timeout(
        const Duration(seconds: 10),
      );
      expect(error.type, WebResourceErrorType.HOST_LOOKUP);
    },
  );

  testWidgets('onReceivedError is not raised for a successful page load', (
    WidgetTester tester,
  ) async {
    final StreamController<String> loadStops =
        StreamController<String>.broadcast();
    final Completer<void> receivedError = Completer<void>();
    addTearDown(loadStops.close);

    await _pumpWebView(
      tester,
      initialUrl: firstUrl,
      onLoadStop: (_, WebUri? url) {
        if (url != null) {
          loadStops.add(url.toString());
        }
      },
      onReceivedError: (_, WebResourceRequest __, WebResourceError ___) {
        receivedError.complete();
      },
    );
    await _waitForValue(loadStops.stream, firstUrl);

    await expectLater(
      receivedError.future.timeout(const Duration(seconds: 1)),
      throwsA(isA<TimeoutException>()),
    );
  });

  testWidgets('setSettings applies updated webview settings', (
    WidgetTester tester,
  ) async {
    final InAppWebViewController controller = await _pumpWebView(tester);
    await _loadFixture(controller);

    await expectLater(
      controller.setSettings(
        settings: InAppWebViewSettings(
          javaScriptEnabled: true,
          supportZoom: true,
        ),
      ),
      completes,
    );
    expect(
      await controller.evaluateJavascript(
        source: "document.querySelector('h1').textContent",
      ),
      'Fixture Page',
    );
  });
}

typedef _Icon = (String url, String? rel, int? width, int? height);

Future<List<_Icon>> _loadAndGetFavicons(WidgetTester tester, String url) async {
  final Completer<void> loaded = Completer<void>();
  final InAppWebViewController controller = await _pumpWebView(
    tester,
    onLoadStop: (InAppWebViewController controller, WebUri? loadedUrl) {
      if (loadedUrl.toString() == url && !loaded.isCompleted) {
        loaded.complete();
      }
    },
  );
  await controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
  await loaded.future.timeout(const Duration(seconds: 20));
  return <_Icon>[
    for (final Favicon icon in await controller.getFavicons())
      (icon.url.toString(), icon.rel, icon.width, icon.height),
  ];
}

Future<InAppWebViewController> _pumpWebView(
  WidgetTester tester, {
  String initialUrl = 'about:blank',
  InAppWebViewSettings? initialSettings,
  void Function(InAppWebViewController, WebUri?)? onLoadStart,
  void Function(InAppWebViewController, WebUri?)? onLoadStop,
  void Function(InAppWebViewController, int)? onProgressChanged,
  void Function(InAppWebViewController, ConsoleMessage)? onConsoleMessage,
  void Function(InAppWebViewController, WebUri?, bool?)? onUpdateVisitedHistory,
  void Function(InAppWebViewController, int, int)? onScrollChanged,
  void Function(InAppWebViewController, String?)? onTitleChanged,
  void Function(InAppWebViewController, double, double)? onZoomScaleChanged,
  void Function(InAppWebViewController, WebResourceRequest, WebResourceError)?
  onReceivedError,
  Future<JsAlertResponse?> Function(InAppWebViewController, JsAlertRequest)?
  onJsAlert,
  Future<JsConfirmResponse?> Function(InAppWebViewController, JsConfirmRequest)?
  onJsConfirm,
  Future<JsPromptResponse?> Function(InAppWebViewController, JsPromptRequest)?
  onJsPrompt,
  Future<NavigationActionPolicy?> Function(
    InAppWebViewController,
    NavigationAction,
  )?
  shouldOverrideUrlLoading,
}) async {
  final Completer<InAppWebViewController> controllerCompleter =
      Completer<InAppWebViewController>();

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox.expand(
          child: InAppWebView(
            initialSettings: initialSettings,
            initialUrlRequest: URLRequest(url: WebUri(initialUrl)),
            onWebViewCreated: controllerCompleter.complete,
            onLoadStart: onLoadStart,
            onLoadStop: onLoadStop,
            onProgressChanged: onProgressChanged,
            onConsoleMessage: onConsoleMessage,
            onUpdateVisitedHistory: onUpdateVisitedHistory,
            onScrollChanged: onScrollChanged,
            onTitleChanged: onTitleChanged,
            onZoomScaleChanged: onZoomScaleChanged,
            onReceivedError: onReceivedError,
            onJsAlert: onJsAlert,
            onJsConfirm: onJsConfirm,
            onJsPrompt: onJsPrompt,
            shouldOverrideUrlLoading: shouldOverrideUrlLoading,
          ),
        ),
      ),
    ),
  );

  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
  });

  return controllerCompleter.future.timeout(const Duration(seconds: 10));
}

Future<void> _loadFixture(InAppWebViewController controller) async {
  await controller.loadData(data: _fixtureHtml);
  await _waitForFixtureDocument(
    controller,
  ).timeout(const Duration(seconds: 10));
}

Future<void> _waitForFixtureDocument(InAppWebViewController controller) async {
  Object? lastResult;
  final DateTime end = DateTime.now().add(const Duration(seconds: 10));

  while (DateTime.now().isBefore(end)) {
    try {
      final Object? title = await controller.evaluateJavascript(
        source: 'document.title',
      );
      final Object? heading = await controller.evaluateJavascript(
        source: "document.querySelector('h1')?.textContent",
      );
      if (title?.toString() == 'Fixture title' &&
          heading?.toString() == 'Fixture Page') {
        return;
      }
      lastResult = 'title=$title heading=$heading';
    } catch (error) {
      lastResult = error;
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  throw TimeoutException(
    'Fixture page did not become ready. Last result: $lastResult',
  );
}

Future<T> _waitForValue<T>(
  Stream<T> stream,
  T value, {
  Duration timeout = const Duration(seconds: 10),
}) {
  return stream.firstWhere((T event) => event == value).timeout(timeout);
}

Future<Object?> _waitForCondition(
  Future<Object?> Function() poll,
  bool Function(Object? value) isReady, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  Object? lastResult;
  final DateTime end = DateTime.now().add(timeout);

  while (DateTime.now().isBefore(end)) {
    lastResult = await poll();
    if (isReady(lastResult)) {
      return lastResult;
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  throw TimeoutException('Condition not met. Last result: $lastResult');
}

String _htmlPage(String title) {
  return '''
<!doctype html>
<html>
  <head>
    <meta charset="utf-8">
    <title>$title</title>
  </head>
  <body>
    <h1>$title</h1>
    <a id="second-link" href="/second">Second</a>
    <a id="blocked-link" href="/blocked">Blocked</a>
    <script>console.log('$title ready');</script>
  </body>
</html>
''';
}
