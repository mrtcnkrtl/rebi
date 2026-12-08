import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `Semantics(button: true, excludeSemantics: true)` altındaki InkWell/Pressable'ın
/// dokunma eylemini ağaçtan siler: ekran okuyucu "düğme" der ama çift dokunuş
/// hiçbir şey yapmaz. Böyle her sarmalayıcı eylemi `onTap` ile kendisi taşımalı.
void main() {
  test('dışlanmış düğmeler dokunma eylemini Semantics üzerinde taşır', () {
    final missing = <String>[];
    final files = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
    for (final file in files) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].contains('excludeSemantics: true')) continue;
        final indent = lines[i].length - lines[i].trimLeft().length;
        // Sarmalayıcının argümanları: `Semantics(` satırından aynı girintideki `child:`'a kadar.
        var start = i;
        while (start > 0 && !lines[start].contains('Semantics(')) {
          start--;
        }
        var end = i;
        while (end < lines.length - 1) {
          final l = lines[end + 1];
          if (l.length - l.trimLeft().length == indent && l.trimLeft().startsWith('child:')) break;
          end++;
        }
        final args = lines.sublist(start, end + 1).join('\n');
        if (RegExp(r'\bbutton:').hasMatch(args) && !RegExp(r'\bonTap:').hasMatch(args)) {
          missing.add('${file.path.replaceAll('\\', '/')}:${i + 1}');
        }
      }
    }
    expect(missing, isEmpty, reason: 'Semantics(button, excludeSemantics) onTap taşımıyor');
  });
}
