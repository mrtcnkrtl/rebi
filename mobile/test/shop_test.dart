import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rebi/core/shop.dart';
import 'package:rebi/screens/shop/checkout_screen.dart';
import 'package:rebi/ui/widgets/common.dart';

import 'helpers/app_harness.dart';

/// Mobil mağaza: ürün listesi → sepet → adres + sözleşme → iyzico (tarayıcı) → dönüşte sonuç sunucudan.
void main() {
  group('Mağaza çekirdeği', () {
    test('cep telefonu +90 biçimine çevrilir, geçersiz numara reddedilir', () {
      expect(normalizePhone('0532 123 45 67'), '+905321234567');
      expect(normalizePhone('+90 (532) 123-45-67'), '+905321234567');
      expect(normalizePhone('5321234567'), '+905321234567');
      expect(normalizePhone('0212 123 45 67'), '');
      expect(normalizePhone('0532 123'), '');
    });

    test('adres doğrulaması eksik alanları web ile aynı anahtarlarla söyler', () {
      expect(const ShopAddress().errors().keys, containsAll(['recipient', 'phone', 'city', 'district', 'address']));
      const ok = ShopAddress(recipientName: 'Ayşe Y', phone: '05321234567', city: 'İzmir', district: 'Bornova', addressLine: 'Kazımdirik Mah. 1 Sk. No 2');
      expect(ok.errors(), isEmpty);
      expect(ok.toApi()['phone'], '+905321234567');
      expect(ok.toApi()['building_floor_apt'], isNull);
    });

    test('sipariş aşaması: ödeme durumu, sonra en geride kalan alt sipariş', () {
      expect(orderStage({'payment_status': 'pending'}), 'pending');
      expect(orderStage({'payment_status': 'pending', 'needs_attention': true}), 'review');
      expect(orderStage({'payment_status': 'failed'}), 'failed');
      expect(
        orderStage({
          'payment_status': 'paid',
          'sub_orders': [
            {'status': 'in_transit'},
            {'status': 'preparing'},
          ],
        }),
        'preparing',
      );
      expect(stageStep('paid'), 0);
      expect(stageStep('ready_for_pickup'), 1);
      expect(stageStep('completed'), 3);
      expect(stageStep('failed'), -1);
    });

    test('tutar kuruşuyla yazılır', () {
      expect(formatMoney(109800), '₺1.098,00');
      expect(formatMoney(5990), '₺59,90');
    });

    test('stokta olmayan ya da kargoya uygun olmayan ürün satın alınamaz; sepet yalnız satılabilirleri gönderir', () {
      final a = ShopProduct.fromMarketplace(FakeBackend.shopProduct('a'));
      final none = ShopProduct.fromMarketplace(FakeBackend.shopProduct('b', stock: 0));
      final courierOnly = ShopProduct.fromMarketplace({
        ...FakeBackend.shopProduct('c'),
        'buybox_winner': {...(FakeBackend.shopProduct('c')['buybox_winner'] as Map), 'cargo_eligible': false},
      });
      expect(a.purchasable, isTrue);
      expect(none.purchasable, isFalse);
      expect(courierOnly.purchasable, isFalse);

      final cart = ShopCart.instance..resetForTest();
      cart
        ..add('a')
        ..add('a', 30)
        ..add('b');
      expect(cart.lines['a'], ShopCart.maxQty);
      final m = cart.toMarketplace([a, none, courierOnly]);
      expect(m.items, [
        {'offer_id': 'offer-a', 'quantity': ShopCart.maxQty, 'fulfillment_type': 'cargo'},
      ]);
      expect(m.missing, ['b']);
      cart.resetForTest();
    });
  });

  group('Mağaza ekranları', () {
    late List<Uri> opened;

    setUp(() {
      ShopCart.instance.resetForTest();
      opened = [];
      shopPaymentOpener = (url) async {
        opened.add(url);
        return true;
      };
    });
    tearDown(() => ShopCart.instance.resetForTest());

    FakeBackend shopBackend() => FakeBackend()
      ..marketplaceOpen = true
      ..shopProducts = [FakeBackend.shopProduct('serum'), FakeBackend.shopProduct('krem', price: 39900, stock: 0)];

    Future<void> fillAddress(WidgetTester tester) async {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Ayşe Yılmaz');
      await tester.enterText(fields.at(1), '0532 123 45 67');
      await tester.enterText(fields.at(2), 'İstanbul');
      await tester.enterText(fields.at(3), 'Kadıköy');
      await tester.enterText(fields.at(4), 'Bahariye Cad. No: 40 Daire 3');
      await settle(tester);
    }

    Future<void> tapPay(WidgetTester tester) async {
      final pay = find.textContaining(tr('shop.payNow', {'amount': ''}).trim());
      await tester.tap(pay.last);
      await settle(tester);
    }

    testWidgets('ürün eklenir, sepet çubuğundan ödemeye geçilir, ödeme tarayıcıda açılır ve dönüşte sonuç görünür', (tester) async {
      final backend = shopBackend();
      final h = await pumpApp(tester, location: '/dashboard/shop', backend: backend);

      expect(find.text('Ürün serum'), findsOneWidget);
      expect(find.text(tr('mobileShop.outOfStock')), findsOneWidget, reason: 'stoksuz ürün fiyat yerine "Stokta yok" gösterir');
      await tester.tap(find.byTooltip(tr('mobileShop.add')).first);
      await settle(tester);
      expect(ShopCart.instance.lines, {'serum': 1});

      await tapText(tester, tr('mobileShop.cartBar', {'count': 1}));
      expect(h.router.state.uri.path, '/dashboard/shop/checkout');
      expect(find.text('₺549,00'), findsWidgets);
      expect(find.text('₺59,90'), findsWidgets, reason: '₺750 altı kargo ücreti');
      // Siparişe özel ön bilgiler onaydan önce görünür: satıcı kimliği, teslim süresi, cayma ve hijyen istisnası.
      expect(find.text('A3 Biyoteknoloji A.Ş. · Gebze / Kocaeli · sosyal@rebiovil.com'), findsOneWidget);
      expect(find.text(tr('shop.preInfoBoxTitle')), findsOneWidget);
      expect(find.text(tr('shop.preInfoHygiene')), findsOneWidget);

      // Boş form: alan hataları ve sözleşme uyarısı; sunucuya gitmez.
      await tapPay(tester);
      expect(find.text(tr('shop.errPhone')), findsOneWidget);
      expect(find.text(tr('shop.errContracts')), findsOneWidget);
      expect(backend.calls('/marketplace/checkout'), isEmpty);

      await fillAddress(tester);
      final boxes = find.byType(Checkbox);
      await tester.ensureVisible(boxes.first);
      await tester.tap(boxes.first);
      await tester.tap(boxes.last);
      await settle(tester);
      await tapPay(tester);

      final body = backend.bodyOf('/marketplace/checkout');
      expect(body['return_url'], shopReturnUrl);
      expect(body['pre_info_accepted'], isTrue);
      expect(body['distance_contract_accepted'], isTrue);
      expect((body['shipping_address'] as Map)['phone'], '+905321234567');
      expect(body['items'], [
        {'offer_id': 'offer-serum', 'quantity': 1, 'fulfillment_type': 'cargo'},
      ]);
      expect(opened.single.toString(), startsWith('https://sandbox-cpp.iyzipay.com/'));
      expect(pendingOrderId(), 'order-1');

      // Kullanıcı ödedi ve uygulamaya döndü: sonuç sunucudan okunur, sepet boşalır.
      backend.settleShopOrder('order-1', 'paid');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(h.router.state.uri.path, '/dashboard/shop/order/order-1');
      expect(find.text(tr('shop.result_paid')), findsOneWidget);
      expect(ShopCart.instance.count, 0);
      expect(pendingOrderId(), isNull);
    });

    testWidgets('aynı sepetle yeniden denemek ikinci sipariş açmaz (aynı anahtar)', (tester) async {
      final backend = shopBackend();
      ShopCart.instance.add('serum', 2);
      await pumpApp(tester, location: '/dashboard/shop/checkout', backend: backend);
      expect(find.text('₺1.098,00'), findsWidgets);
      expect(find.text(tr('shop.free')), findsWidgets, reason: '₺750 üstü kargo ücretsiz');
      await fillAddress(tester);
      final boxes = find.byType(Checkbox);
      await tester.ensureVisible(boxes.first);
      await tester.tap(boxes.first);
      await tester.tap(boxes.last);
      await settle(tester);
      await tapPay(tester);
      await tapPay(tester);
      final keys = backend.calls('/marketplace/checkout').map((r) => (jsonDecode(r.body) as Map)['idempotency_key']).toSet();
      expect(keys.length, 1);
      expect(backend.shopOrders.length, 1);
    });

    testWidgets('stok o anda tükenirse anlaşılır uyarı çıkar, tarayıcı açılmaz', (tester) async {
      final backend = shopBackend()..checkoutFailCode = 'stock_unavailable';
      ShopCart.instance.add('serum');
      await pumpApp(tester, location: '/dashboard/shop/checkout', backend: backend);
      await fillAddress(tester);
      final boxes = find.byType(Checkbox);
      await tester.ensureVisible(boxes.first);
      await tester.tap(boxes.first);
      await tester.tap(boxes.last);
      await settle(tester);
      await tapPay(tester);
      expect(find.text(tr('shop.errStock')), findsOneWidget);
      expect(opened, isEmpty);
    });

    testWidgets('başarısız ödeme: sonuç ekranı yeniden denemeyi sunar, sepet korunur', (tester) async {
      final backend = shopBackend();
      ShopCart.instance.add('serum');
      backend.shopOrders.add({
        'id': 'order-9',
        'order_no': 'RB-TEST-9',
        'payment_status': 'failed',
        'grand_total_minor': 60890,
        'currency': 'TRY',
        'sub_orders': [],
      });
      await pumpApp(tester, location: '/dashboard/shop/order/order-9', backend: backend);
      expect(find.text(tr('shop.result_failed')), findsOneWidget);
      expect(find.text(tr('shop.retryPayment')), findsOneWidget);
      expect(ShopCart.instance.count, 1);
    });

    testWidgets('onay bağlantısı fiziksel ürün ön bilgilendirmesini açar (Plus metnini değil)', (tester) async {
      final backend = shopBackend();
      ShopCart.instance.add('serum');
      final h = await pumpApp(tester, location: '/dashboard/shop/checkout', backend: backend);
      final link = find.text(tr('shop.preInfoLink'));
      await tester.ensureVisible(link);
      await tester.tap(link);
      await settle(tester);
      expect(h.router.state.uri.path, '/urun-on-bilgilendirme');
      expect(find.text(tr('legal.goodsPreInfoTitle')), findsWidgets);
    });

    testWidgets('Siparişlerim siparişleri aşamasıyla listeler', (tester) async {
      final backend = shopBackend();
      backend.shopOrders.add({
        'id': 'order-7',
        'order_no': 'RB-TEST-7',
        'payment_status': 'paid',
        'grand_total_minor': 60890,
        'currency': 'TRY',
        'created_at': '2026-12-10T10:00:00+00:00',
        'sub_orders': [
          {'id': 's1', 'merchant_name': 'Rebi Resmi Mağazası', 'status': 'in_transit', 'items': []},
        ],
      });
      await pumpApp(tester, location: '/dashboard/shop/orders', backend: backend);
      expect(find.text('RB-TEST-7'), findsOneWidget);
      expect(find.text(tr('shop.stage_in_transit')), findsWidgets);
      expect(find.text('₺608,90'), findsOneWidget);
    });

    testWidgets('teslim edilen pakette sorun bildirilir, talep durumu kartta görünür', (tester) async {
      final backend = shopBackend();
      backend.shopOrders.add({
        'id': 'order-9',
        'order_no': 'RB-TEST-9',
        'payment_status': 'paid',
        'grand_total_minor': 60890,
        'currency': 'TRY',
        'created_at': '2026-12-10T10:00:00+00:00',
        'sub_orders': [
          {
            'id': 's9',
            'merchant_name': 'Rebi Resmi Mağazası',
            'status': 'delivered',
            'delivered_at': DateTime.now().toUtc().toIso8601String(),
            'items': [
              {'id': 'i9', 'quantity': 1, 'line_gross_minor': 54900, 'product_snapshot': {'name_tr': 'Serum'}},
            ],
          },
        ],
      });
      await pumpApp(tester, location: '/dashboard/shop/orders', backend: backend);
      await tapText(tester, tr('shop.orderDetails'));
      expect(find.textContaining(tr('shop.returnDeadline', {'date': ''}).trim()), findsOneWidget);
      await tapText(tester, tr('shop.returnOpen'));

      // Cayma: bant onayı olmadan gönderilemez.
      final send = find.widgetWithText(PrimaryButton, tr('shop.returnSend'));
      expect(tester.widget<PrimaryButton>(send).onPressed, isNull);

      await tapText(tester, tr('shop.reason_damaged_in_transit'));
      await tester.enterText(find.byType(TextField).last, 'Kutu ezik geldi, şişe çatlak.');
      await settle(tester);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await settle(tester);

      final body = backend.bodyOf('/marketplace/sub-orders/s9/disputes');
      expect(body['reason'], 'damaged_in_transit');
      expect(body['hygiene_seal_intact'], isFalse);
      expect(body['description'], 'Kutu ezik geldi, şişe çatlak.');
      expect(find.text('${tr('shop.reason_damaged_in_transit')} · ${tr('shop.returnStatus_merchant_review')}'), findsOneWidget);
      expect(find.text(tr('shop.returnOpen')), findsNothing, reason: 'açık talep varken ikinci talep düğmesi çıkmaz');
    });

    testWidgets('teslim onayından sonra da bir kez sorun bildirilebilir', (tester) async {
      final backend = shopBackend();
      Map<String, dynamic> order(String id, List<Map<String, dynamic>> disputes) => {
            'id': 'order-$id',
            'order_no': 'RB-TEST-$id',
            'payment_status': 'paid',
            'grand_total_minor': 60890,
            'currency': 'TRY',
            'created_at': '2026-12-10T10:00:00+00:00',
            'sub_orders': [
              {
                'id': 's$id',
                'merchant_name': 'Rebi Resmi Mağazası',
                'status': 'completed',
                'delivered_at': '2026-01-10T10:00:00+00:00',
                'items': const [],
                'disputes': disputes,
              },
            ],
          };
      backend.shopOrders.add(order('10', []));
      await pumpApp(tester, location: '/dashboard/shop/orders', backend: backend);
      await tapText(tester, tr('shop.orderDetails'));
      expect(find.text(tr('shop.returnOpen')), findsOneWidget, reason: 'ayıplı mal hakkı teslim onayıyla bitmez');
      expect(find.text(tr('shop.returnByEmail')), findsNothing);
    });

    testWidgets('kabul edilen caymada iade kargosu talimatı gösterilir, yeni talep açılmaz', (tester) async {
      final backend = shopBackend();
      backend.shopOrders.add({
        'id': 'order-11',
        'order_no': 'RB-TEST-11',
        'payment_status': 'paid',
        'grand_total_minor': 60890,
        'currency': 'TRY',
        'created_at': '2026-12-10T10:00:00+00:00',
        'sub_orders': [
          {
            'id': 's11',
            'merchant_name': 'Rebi Resmi Mağazası',
            'status': 'dispute_opened',
            'delivered_at': DateTime.now().toUtc().toIso8601String(),
            'items': const [],
            'disputes': [
              {'id': 'd11', 'reason': 'unopened_withdrawal', 'status': 'return_shipping', 'return_instructions': 'Yurtiçi kodu 4455'},
            ],
          },
        ],
      });
      await pumpApp(tester, location: '/dashboard/shop/orders', backend: backend);
      await tapText(tester, tr('shop.orderDetails'));
      expect(find.text(tr('shop.returnShipBack')), findsOneWidget);
      expect(find.text('“Yurtiçi kodu 4455”'), findsOneWidget);
      expect(find.text(tr('shop.returnOpen')), findsNothing);
    });

    testWidgets('Rafım: pazaryeri açıkken mağaza uygulamada açılır', (tester) async {
      final h = await pumpApp(tester, location: '/dashboard/shelf', backend: shopBackend());
      await tapText(tester, tr('mobileShelf.storeOpen'));
      expect(h.router.state.uri.path, '/dashboard/shop');
    });
  });
}
