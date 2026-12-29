// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

/// Tizen implementation of [PlatformWebStorage].
class TizenWebStorage extends PlatformWebStorage {
  /// Creates a new [TizenWebStorage].
  TizenWebStorage(super.params) : super.implementation();

  @override
  void dispose() {
    localStorage.dispose();
    sessionStorage.dispose();
  }
}

/// Implements [PlatformStorage] by running JavaScript in the current page.
mixin _TizenStorage on PlatformStorage {
  String get _storage => 'window.${webStorageType.toNativeValue()}';

  Future<dynamic> _evaluate(String source) async =>
      controller?.evaluateJavascript(source: source);

  /// Evaluates an [expression] that results in a string or null.
  Future<String?> _evaluateString(String expression) async {
    // NOTE: The string is wrapped in a list because evaluateJavascript would
    // decode a bare string such as "123" into a number.
    final dynamic result = await _evaluate('[$expression];');
    return result is List ? result.first as String? : null;
  }

  @override
  Future<int?> length() async {
    final dynamic result = await _evaluate('$_storage.length;');
    return result is num ? result.toInt() : null;
  }

  @override
  Future<void> setItem({required String key, required dynamic value}) async {
    final String item = value is String ? value : json.encode(value);
    await _evaluate(
      '$_storage.setItem(${json.encode(key)}, ${json.encode(item)});',
    );
  }

  @override
  Future<dynamic> getItem({required String key}) async {
    final String? item = await _evaluateString(
      '$_storage.getItem(${json.encode(key)})',
    );
    if (item == null) {
      return null;
    }
    try {
      return json.decode(item);
    } on FormatException {
      return item;
    }
  }

  @override
  Future<void> removeItem({required String key}) async {
    await _evaluate('$_storage.removeItem(${json.encode(key)});');
  }

  @override
  Future<List<WebStorageItem>> getItems() async {
    final dynamic items = await _evaluate('''
Array.from({length: $_storage.length}, function(_, i) {
  var key = $_storage.key(i);
  return [key, $_storage.getItem(key)];
});
''');
    return <WebStorageItem>[
      if (items is List)
        for (final List<dynamic> item in items.cast<List<dynamic>>())
          WebStorageItem(key: item[0] as String, value: item[1]),
    ];
  }

  @override
  Future<void> clear() async {
    await _evaluate('$_storage.clear();');
  }

  @override
  Future<String> key({required int index}) async {
    final String? key = await _evaluateString('$_storage.key($index)');
    return key!;
  }

  @override
  void dispose() {}
}

/// Tizen implementation of [PlatformLocalStorage].
class TizenLocalStorage extends PlatformLocalStorage with _TizenStorage {
  /// Creates a new [TizenLocalStorage].
  TizenLocalStorage(super.params) : super.implementation();

  @override
  PlatformInAppWebViewController? get controller => params.controller;
}

/// Tizen implementation of [PlatformSessionStorage].
class TizenSessionStorage extends PlatformSessionStorage with _TizenStorage {
  /// Creates a new [TizenSessionStorage].
  TizenSessionStorage(super.params) : super.implementation();

  @override
  PlatformInAppWebViewController? get controller => params.controller;
}
