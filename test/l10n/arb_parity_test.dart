import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, String> _messages(String path) => <String, String>{
  for (final e in (jsonDecode(
    File(path).readAsStringSync(),
  ) as Map<String, dynamic>).entries)
    if (!e.key.startsWith('@')) e.key: e.value as String,
};

/// `{name}` and `{name, plural, ...}` arguments of a message.
Set<String> _args(String message) =>
    RegExp(r'\{(\w+)[,}]').allMatches(message).map((m) => m.group(1)!).toSet();

/// The plural cases used (`=0{`, `one{`, `other{`, ...).
List<String> _cases(String message) =>
    RegExp(r'(?:=\d+|zero|one|two|few|many|other)\{')
        .allMatches(message)
        .map((m) => m.group(0)!)
        .toList()
      ..sort();

void main() {
  final en = _messages('lib/l10n/app_en.arb');

  for (final locale in <String>['hi', 'bn']) {
    final tr = _messages('lib/l10n/app_$locale.arb');

    test('app_$locale.arb translates every message', () {
      expect(en.keys.toSet().difference(tr.keys.toSet()), isEmpty);
      expect(tr.keys.toSet().difference(en.keys.toSet()), isEmpty);
    });

    test('app_$locale.arb keeps every placeholder and plural case', () {
      for (final key in en.keys) {
        expect(_args(tr[key]!), _args(en[key]!), reason: '$locale $key');
        // Languages count differently, so a translation may add plural
        // cases, but it must keep every case the English message has.
        expect(
          _cases(tr[key]!),
          containsAll(_cases(en[key]!)),
          reason: '$locale $key',
        );
        expect(tr[key]!.trim(), isNotEmpty, reason: '$locale $key');
      }
    });
  }

  // Hindi and Bengali plural rules put 0 in the "one" category, so a
  // message with only `=1{` and `other{` shows the "1" text for a count of
  // 0 ("1 कवर कॉपी नहीं हो सका" for none). An explicit `=0{` prevents that.
  for (final locale in <String>['hi', 'bn']) {
    test('app_$locale.arb gives every =1 plural a =0 case', () {
      final tr = _messages('lib/l10n/app_$locale.arb');
      for (final e in tr.entries) {
        final cases = _cases(e.value);
        if (cases.contains('=1{') && !cases.contains('one{')) {
          expect(cases, contains('=0{'), reason: '$locale ${e.key}');
        }
      }
    });
  }

  test('every English message has a non-empty string', () {
    for (final e in en.entries) {
      expect(e.value.trim(), isNotEmpty, reason: e.key);
    }
  });
}
