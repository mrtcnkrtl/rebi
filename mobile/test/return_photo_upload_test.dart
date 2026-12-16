import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rebi/core/api.dart';
import 'package:rebi/core/shop.dart';

void main() {
  tearDown(() => apiHttpClient = http.Client());

  test('iade fotoğrafı multipart olarak paketin yükleme ucuna gider, dönen yol okunur', () async {
    http.Request? seen;
    apiHttpClient = MockClient((req) async {
      seen = req;
      return http.Response(jsonEncode({'path': 'u1/s1/${'a' * 32}.jpg'}), 200);
    });
    final path = await const ShopApi().uploadReturnPhoto('u1', 's1', [0xff, 0xd8, 0xff, 0x00], 'kutu.jpg');
    expect(path, 'u1/s1/${'a' * 32}.jpg');
    expect(seen!.method, 'POST');
    expect(seen!.url.path, endsWith('/marketplace/sub-orders/s1/return-photos'));
    expect(seen!.url.queryParameters['user_id'], 'u1');
    expect(seen!.headers['content-type'], startsWith('multipart/form-data'));
    expect(utf8.decode(seen!.bodyBytes, allowMalformed: true), contains('filename="kutu.jpg"'));
  });

  test('yükleme reddedilirse hata koduyla ShopException atılır', () async {
    apiHttpClient = MockClient((_) async => http.Response.bytes(
        utf8.encode(jsonEncode({'detail': {'code': 'photo_content', 'message': 'Dosya bir fotoğraf gibi görünmüyor.'}})), 400));
    await expectLater(
      const ShopApi().uploadReturnPhoto('u1', 's1', [1, 2, 3], 'x.jpg'),
      throwsA(isA<ShopException>().having((e) => e.status, 'status', 400)),
    );
  });
}
