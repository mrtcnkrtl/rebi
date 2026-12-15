import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Mobil çeviri dosyalarının yapısal denetimi. `jsonDecode` aynı nesnede iki kez yazılmış anahtarda sessizce sonuncuyu
/// alır; birleşmelerde bir blok iki kez kalırsa ilk yarıdaki metinler fark edilmeden kaybolur.
void main() {
  const files = ['assets/mobile_locales/tr/mobile.json', 'assets/mobile_locales/en/mobile.json'];

  test('denetim yinelenen anahtarı yolu ile bulur; dizideki nesneler ve dizgi içi tırnak karışmaz', () {
    const src = r'{"a":{"b":1,"b":2},"c":[{"d":1},{"d":2}],"e":{"f":{"g":"x \"g\" y","g":3}},"h":"{\"i\":1}"}';
    expect(duplicateKeys(src), ['a.b', 'e.f.g']);
  });

  for (final path in files) {
    test('$path içinde aynı nesnede yinelenen anahtar yok', () {
      expect(duplicateKeys(File(path).readAsStringSync()), isEmpty);
    });
  }

  test('Türkçe ve İngilizce aynı anahtarlara sahip', () {
    Set<String> keys(String path) => leafKeys(jsonDecode(File(path).readAsStringSync()) as Map).toSet();
    final tr = keys(files[0]);
    final en = keys(files[1]);
    expect(tr.difference(en), isEmpty, reason: 'yalnızca Türkçede');
    expect(en.difference(tr), isEmpty, reason: 'yalnızca İngilizcede');
  });
}

Iterable<String> leafKeys(Map map, [String prefix = '']) sync* {
  for (final e in map.entries) {
    final key = prefix.isEmpty ? '${e.key}' : '$prefix.${e.key}';
    if (e.value is Map) {
      yield* leafKeys(e.value as Map, key);
    } else {
      yield key;
    }
  }
}

/// Aynı nesne içinde birden fazla yazılmış anahtarların yolları (`a.b`).
List<String> duplicateKeys(String src) {
  final dups = <String>[];
  // Her açık kap için: nesne mi, gördüğü anahtarlar, kendi yolu; ve sıradaki dizgi anahtar mı.
  final stack = <({bool isObject, Set<String> seen, String path})>[];
  var expectKey = false;
  String? lastKey;
  var i = 0;
  while (i < src.length) {
    final ch = src[i];
    if (ch == '"') {
      final sb = StringBuffer();
      i++;
      while (src[i] != '"') {
        if (src[i] == r'\') {
          sb.write(src[i]);
          i++;
        }
        sb.write(src[i]);
        i++;
      }
      i++;
      if (expectKey && stack.isNotEmpty && stack.last.isObject) {
        final key = sb.toString();
        final top = stack.last;
        if (!top.seen.add(key)) dups.add(top.path.isEmpty ? key : '${top.path}.$key');
        lastKey = key;
        expectKey = false;
      }
      continue;
    }
    switch (ch) {
      case '{':
      case '[':
        final parent = stack.isEmpty ? null : stack.last;
        final path = parent == null
            ? ''
            : parent.isObject
                ? (parent.path.isEmpty ? '$lastKey' : '${parent.path}.$lastKey')
                : parent.path;
        stack.add((isObject: ch == '{', seen: <String>{}, path: path));
        expectKey = ch == '{';
      case '}':
      case ']':
        stack.removeLast();
        expectKey = false;
      case ',':
        expectKey = stack.isNotEmpty && stack.last.isObject;
    }
    i++;
  }
  return dups;
}
