import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'local_store.dart';

/// Pazaryeri mağazası (web: `lib/storeApi.js` + `lib/shopApi.js`). Fiyat, stok ve sipariş durumu her zaman sunucudan;
/// cihazda yalnız sepet (slug + adet), son teslimat adresi ve yarım kalan ödemenin sipariş kimliği tutulur.

/// iyzico ödemesinden sonra tarayıcının uygulamayı açtığı adres (sunucunun izin listesinde; AndroidManifest/Info.plist).
const shopReturnUrl = 'com.rebiovil.rebi://shop-return';

class ShopProduct {
  const ShopProduct({
    required this.slug,
    required this.nameTr,
    this.nameEn,
    this.sizeLabel,
    this.productType,
    this.summaryTr,
    this.summaryEn,
    this.offerId,
    this.priceMinor,
    this.currency = 'TRY',
    this.sellerName = '',
    this.stock = 0,
    this.cargoEligible = false,
    this.tempSensitive = false,
  });

  final String slug;
  final String nameTr;
  final String? nameEn;
  final String? sizeLabel;
  final String? productType;
  final String? summaryTr;
  final String? summaryEn;
  final String? offerId;
  final int? priceMinor;
  final String currency;
  final String sellerName;
  final int stock;
  final bool cargoEligible;
  final bool tempSensitive;

  /// Satın alınabilir: öne çıkan teklif var, stokta ve kargoyla gönderilebiliyor (mobilde kurye yok).
  bool get purchasable => offerId != null && (priceMinor ?? 0) > 0 && stock > 0 && cargoEligible;

  String name(String lang) => (lang.startsWith('en') ? nameEn : null)?.trim().isNotEmpty == true ? nameEn! : nameTr;

  String? summary(String lang) {
    final s = lang.startsWith('en') ? (summaryEn ?? summaryTr) : summaryTr;
    return (s == null || s.trim().isEmpty) ? null : s;
  }

  /// `GET /marketplace/products` öğesi (ya da detaydaki `product` + üstteki `buybox_winner`).
  factory ShopProduct.fromMarketplace(Map<String, dynamic> json, {Map<String, dynamic>? buybox}) {
    final offer = buybox ?? (json['buybox_winner'] is Map ? Map<String, dynamic>.from(json['buybox_winner'] as Map) : null);
    int? asInt(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'));
    return ShopProduct(
      slug: '${json['slug'] ?? ''}',
      nameTr: '${json['name_tr'] ?? json['slug'] ?? ''}',
      nameEn: json['name_en']?.toString(),
      sizeLabel: json['size_label']?.toString(),
      productType: json['product_type']?.toString(),
      summaryTr: json['summary_tr']?.toString(),
      summaryEn: json['summary_en']?.toString(),
      offerId: offer?['offer_id']?.toString(),
      priceMinor: asInt(offer?['price_minor']),
      currency: '${offer?['currency'] ?? 'TRY'}',
      sellerName: '${offer?['merchant_name'] ?? ''}',
      stock: asInt(offer?['available_stock']) ?? 0,
      cargoEligible: offer?['cargo_eligible'] == true,
      tempSensitive: json['temp_sensitive'] == true,
    );
  }
}

/// Kuruşlu tutar: ₺1.098,00 (ödeme ve sipariş ekranları kuruşu yuvarlamaz).
String formatMoney(int minor, {String currency = 'TRY', String lang = 'tr'}) {
  final locale = lang.startsWith('en') ? 'en_GB' : 'tr_TR';
  final symbol = currency == 'TRY' ? '₺' : '$currency ';
  return NumberFormat.currency(locale: locale, symbol: symbol, decimalDigits: 2).format(minor / 100);
}

/// Türkiye cep telefonu → +905xxxxxxxxx; geçersizse boş.
/// Ön bilgilendirmedeki satıcı kimliği: unvan · adres · MERSİS · e-posta · telefon (yalnız dolu alanlar).
String sellerIdentityLine(Object? seller, String mersisLabel) {
  if (seller is! Map) return '';
  final mersis = '${seller['mersis_no'] ?? ''}';
  return [
    '${seller['legal_name'] ?? ''}',
    '${seller['address'] ?? ''}',
    if (mersis.isNotEmpty) '$mersisLabel $mersis',
    '${seller['email'] ?? ''}',
    '${seller['phone'] ?? ''}',
  ].where((x) => x.trim().isNotEmpty).join(' · ');
}

String normalizePhone(String raw) {
  var d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('90')) d = d.substring(2);
  if (d.startsWith('0')) d = d.substring(1);
  return RegExp(r'^5\d{9}$').hasMatch(d) ? '+90$d' : '';
}

class ShopAddress {
  const ShopAddress({
    this.recipientName = '',
    this.phone = '',
    this.city = '',
    this.district = '',
    this.addressLine = '',
    this.apartment = '',
    this.note = '',
  });

  final String recipientName;
  final String phone;
  final String city;
  final String district;
  final String addressLine;
  final String apartment;
  final String note;

  /// Alan → çeviri anahtarı (web ile aynı `shop.err*`). Boşsa adres geçerli.
  Map<String, String> errors() => {
        if (recipientName.trim().length < 3) 'recipient': 'shop.errName',
        if (normalizePhone(phone).isEmpty) 'phone': 'shop.errPhone',
        if (city.trim().length < 2) 'city': 'shop.errCity',
        if (district.trim().length < 2) 'district': 'shop.errDistrict',
        if (addressLine.trim().length < 10) 'address': 'shop.errAddress',
      };

  Map<String, dynamic> toApi() => {
        'recipient_name': recipientName.trim(),
        'phone': normalizePhone(phone),
        'city': city.trim(),
        'district': district.trim(),
        'address_line': addressLine.trim(),
        'building_floor_apt': apartment.trim().isEmpty ? null : apartment.trim(),
        'delivery_note': note.trim().isEmpty ? null : note.trim(),
      };

  Map<String, dynamic> toJson() => {
        'recipient_name': recipientName,
        'phone': phone,
        'city': city,
        'district': district,
        'address_line': addressLine,
        'building_floor_apt': apartment,
        'delivery_note': note,
      };

  factory ShopAddress.fromJson(Map<String, dynamic> j) => ShopAddress(
        recipientName: '${j['recipient_name'] ?? ''}',
        phone: '${j['phone'] ?? ''}',
        city: '${j['city'] ?? ''}',
        district: '${j['district'] ?? ''}',
        addressLine: '${j['address_line'] ?? ''}',
        apartment: '${j['building_floor_apt'] ?? ''}',
        note: '${j['delivery_note'] ?? ''}',
      );
}

/// Siparişin alıcıya gösterilecek tek aşaması (web: `orderStage`).
String orderStage(Map<String, dynamic>? order) {
  if (order == null) return 'pending';
  final pay = order['payment_status'];
  if (pay == 'failed') return 'failed';
  if (pay == 'refunded') return 'refunded';
  if (pay != 'paid' && pay != 'partially_refunded') return order['needs_attention'] == true ? 'review' : 'pending';
  const rank = ['paid', 'accepted', 'preparing', 'ready_for_pickup', 'in_transit', 'delivered', 'completed'];
  final subs = order['sub_orders'] is List ? order['sub_orders'] as List : const [];
  var low = rank.length - 1;
  for (final s in subs) {
    final i = s is Map ? rank.indexOf('${s['status']}') : -1;
    if (i >= 0 && i < low) low = i;
  }
  return subs.isEmpty ? 'paid' : rank[low];
}

/// Aşama çubuğundaki yer: Alındı, Hazırlanıyor, Yolda, Teslim edildi (yoksa -1).
int stageStep(String stage) => switch (stage) {
      'paid' => 0,
      'accepted' || 'preparing' || 'ready_for_pickup' => 1,
      'in_transit' => 2,
      'delivered' || 'completed' => 3,
      _ => -1,
    };

class ShopException implements Exception {
  ShopException(this.code, this.message, {this.status = 0});
  final String code;
  final String message;
  final int status;
  @override
  String toString() => message;
}

String _errCode(ApiResponse res) {
  final d = res.data['detail'];
  return d is Map && d['code'] is String ? d['code'] as String : '';
}

ShopException _fail(ApiResponse res) => ShopException(_errCode(res), apiErrorMessage(res), status: res.status);

/// Mağaza uçları. Testlerde `apiHttpClient` ile sahte istemci takılır.
class ShopApi {
  const ShopApi();

  /// Pazaryeri açık mı? Kapalıysa uygulama eskisi gibi web vitrinine yönlendirir.
  Future<bool> marketplaceOpen() async {
    try {
      final res = await apiGet('/store/status', auth: false);
      return res.ok && res.data['marketplace'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<List<ShopProduct>> products() async {
    final res = await apiGet('/marketplace/products', auth: false);
    if (!res.ok) throw _fail(res);
    final raw = res.data['products'];
    return [
      if (raw is List)
        for (final p in raw)
          if (p is Map) ShopProduct.fromMarketplace(Map<String, dynamic>.from(p)),
    ];
  }

  Future<Map<String, dynamic>> quote(List<Map<String, dynamic>> items) async {
    final res = await apiPost('/marketplace/quote', {'items': items});
    if (!res.ok) throw _fail(res);
    return res.data;
  }

  Future<Map<String, dynamic>> checkout({
    required String userId,
    required List<Map<String, dynamic>> items,
    required ShopAddress address,
    required String idempotencyKey,
  }) async {
    final res = await apiPost('/marketplace/checkout', {
      'user_id': userId,
      'items': items,
      'shipping_address': address.toApi(),
      'return_url': shopReturnUrl,
      'idempotency_key': idempotencyKey,
      'pre_info_accepted': true,
      'distance_contract_accepted': true,
    }, timeout: apiLongTimeout);
    if (!res.ok) throw _fail(res);
    final order = res.data['order'];
    if (order is! Map || '${order['checkout_url'] ?? ''}'.isEmpty) {
      throw ShopException('payment_init_failed', '', status: res.status);
    }
    return Map<String, dynamic>.from(order);
  }

  Future<List<Map<String, dynamic>>> orders(String userId) async {
    final res = await apiGet('/marketplace/orders', query: {'user_id': userId});
    if (!res.ok) throw _fail(res);
    final raw = res.data['orders'];
    return [
      if (raw is List)
        for (final o in raw)
          if (o is Map) Map<String, dynamic>.from(o),
    ];
  }

  Future<Map<String, dynamic>> order(String userId, String orderId) async {
    final res = await apiGet('/marketplace/orders/${Uri.encodeComponent(orderId)}', query: {'user_id': userId});
    if (!res.ok) throw _fail(res);
    return Map<String, dynamic>.from(res.data['order'] as Map);
  }

  /// Teslim edilmiş paket için cayma / sorun talebi.
  /// İade fotoğrafı: sunucu özel depoya kaydeder; dönen yol talep açılırken gönderilir.
  Future<String> uploadReturnPhoto(String userId, String subOrderId, List<int> bytes, String filename) async {
    final res = await apiUploadBytes('/marketplace/sub-orders/${Uri.encodeComponent(subOrderId)}/return-photos', bytes, filename,
        query: {'user_id': userId});
    if (!res.ok) throw _fail(res);
    return '${res.data['path'] ?? ''}';
  }

  Future<void> openReturn(String userId, String subOrderId,
      {required String reason,
      bool hygieneSealIntact = false,
      String description = '',
      String? itemId,
      List<String> photos = const []}) async {
    final res = await apiPost('/marketplace/sub-orders/${Uri.encodeComponent(subOrderId)}/disputes', {
      'user_id': userId,
      'reason': reason,
      'hygiene_seal_intact': hygieneSealIntact,
      'description': description.isEmpty ? null : description,
      'sub_order_item_id': itemId,
      'evidence_photos': photos,
    });
    if (!res.ok) throw _fail(res);
  }
}

const returnPhotoLimit = 5;

const returnReasons = [
  'unopened_withdrawal',
  'damaged_in_transit',
  'wrong_item',
  'missing_item',
  'expired_product',
  'counterfeit_suspect',
];

/// Cayma süresinin son günü (teslimden 14 gün); teslim tarihi yoksa null.
DateTime? withdrawalDeadline(Object? deliveredAt) {
  final d = DateTime.tryParse('${deliveredAt ?? ''}');
  return d?.add(const Duration(days: 14));
}

/// Sepet: yalnız slug + adet (web ile aynı anahtar ve biçim). Fiyat ödeme anında sunucudan gelir.
class ShopCart extends ChangeNotifier {
  ShopCart._();
  static final ShopCart instance = ShopCart._();

  static const storageKey = 'rebi_store_cart_v1';
  static const maxLines = 20;
  static const maxQty = 10;

  final Map<String, int> _lines = {};
  bool _loaded = false;

  Map<String, int> get lines {
    _ensure();
    return Map.unmodifiable(_lines);
  }

  int get count {
    _ensure();
    return _lines.values.fold(0, (a, b) => a + b);
  }

  void _ensure() {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = LocalStore.instance.getJson(storageKey);
      if (raw is List) {
        for (final item in raw) {
          if (item is! Map) continue;
          final slug = '${item['slug'] ?? ''}';
          final q = item['quantity'];
          if (slug.isEmpty || q is! int || q < 1) continue;
          _lines[slug] = ((_lines[slug] ?? 0) + q).clamp(1, maxQty);
          if (_lines.length >= maxLines) break;
        }
      }
    } catch (_) {
      /* LocalStore hazır değil (test): boş sepet */
    }
  }

  void _save() {
    try {
      LocalStore.instance.setJson(storageKey, [
        for (final e in _lines.entries) {'slug': e.key, 'quantity': e.value},
      ]);
    } catch (_) {
      /* yazılamadı */
    }
    notifyListeners();
  }

  void add(String slug, [int qty = 1]) {
    _ensure();
    if (!_lines.containsKey(slug) && _lines.length >= maxLines) return;
    _lines[slug] = ((_lines[slug] ?? 0) + qty).clamp(1, maxQty);
    _save();
  }

  void setQty(String slug, int qty) {
    _ensure();
    if (qty < 1) {
      _lines.remove(slug);
    } else {
      _lines[slug] = qty.clamp(1, maxQty);
    }
    _save();
  }

  void clear() {
    _ensure();
    _lines.clear();
    _save();
  }

  /// Sepet → pazaryeri satırları; satın alınamayanlar `missing`.
  ({List<Map<String, dynamic>> items, List<String> missing}) toMarketplace(List<ShopProduct> catalog) {
    _ensure();
    final bySlug = {for (final p in catalog) p.slug: p};
    final items = <Map<String, dynamic>>[];
    final missing = <String>[];
    _lines.forEach((slug, qty) {
      final p = bySlug[slug];
      if (p != null && p.purchasable) {
        items.add({'offer_id': p.offerId, 'quantity': qty, 'fulfillment_type': 'cargo'});
      } else {
        missing.add(slug);
      }
    });
    return (items: items, missing: missing);
  }

  @visibleForTesting
  void resetForTest() {
    _lines.clear();
    _loaded = true;
  }
}

/// Aynı sepet için aynı anahtar: iki kez dokunmak ya da geri dönüp yeniden denemek ikinci sipariş açmaz.
String checkoutKeyFor(List<Map<String, dynamic>> items) {
  final sig = (items.map((i) => '${i['offer_id']}x${i['quantity']}').toList()..sort()).join(',');
  const key = 'rebi_checkout_key_v1';
  try {
    final saved = LocalStore.instance.getJson(key);
    if (saved is Map && saved['signature'] == sig && saved['key'] is String) return saved['key'] as String;
    final fresh = const Uuid().v4();
    LocalStore.instance.setJson(key, {'signature': sig, 'key': fresh});
    return fresh;
  } catch (_) {
    return const Uuid().v4();
  }
}

void forgetCheckoutKey() {
  try {
    LocalStore.instance.remove('rebi_checkout_key_v1');
  } catch (_) {}
}

const _addressKey = 'rebi_shop_address_v1';
const _pendingKey = 'rebi_shop_pending_order_v1';

ShopAddress? loadSavedAddress(String userId) {
  try {
    final saved = LocalStore.instance.getJson(_addressKey);
    if (saved is Map && saved['userId'] == userId && saved['address'] is Map) {
      return ShopAddress.fromJson(Map<String, dynamic>.from(saved['address'] as Map));
    }
  } catch (_) {}
  return null;
}

void saveAddress(String userId, ShopAddress a) {
  try {
    LocalStore.instance.setJson(_addressKey, {'userId': userId, 'address': a.toJson()});
  } catch (_) {}
}

/// Tarayıcıda ödemesi süren sipariş: uygulamaya dönünce sonucu sormak için.
String? pendingOrderId() {
  try {
    final v = LocalStore.instance.getString(_pendingKey);
    return (v == null || v.isEmpty) ? null : v;
  } catch (_) {
    return null;
  }
}

void setPendingOrder(String? orderId) {
  try {
    if (orderId == null) {
      LocalStore.instance.remove(_pendingKey);
    } else {
      LocalStore.instance.setString(_pendingKey, orderId);
    }
  } catch (_) {}
}
