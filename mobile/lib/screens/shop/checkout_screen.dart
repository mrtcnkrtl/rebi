import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/demo_user.dart';
import '../../core/i18n.dart';
import '../../core/shop.dart';
import '../../state/auth_controller.dart';
import '../../state/theme_controller.dart';
import '../../ui/brand/palette.dart';
import '../../ui/shell/page_stage.dart';
import '../../ui/tw.dart';
import '../../ui/widgets/common.dart';
import '../../ui/widgets/skeleton.dart';

/// Ödeme açmak için tarayıcı (testlerde sahte).
typedef OpenPaymentPage = Future<bool> Function(Uri url);

Future<bool> _openExternal(Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);

/// Ödeme sayfasını açan işlev; testler tarayıcı yerine kaydedici takar.
@visibleForTesting
OpenPaymentPage shopPaymentOpener = _openExternal;

/// Sepet + teslimat adresi + sözleşme onayı → iyzico ödeme sayfası (tarayıcıda). Uygulamaya dönülünce
/// (iyzico yönlendirmesiyle ya da elle) sipariş sonucu sunucudan okunur.
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key, this.api = const ShopApi()});

  final ShopApi api;

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> with WidgetsBindingObserver {
  List<ShopProduct> _catalog = const [];
  Map<String, dynamic>? _quote;
  List<String> _missing = const [];
  String _stage = 'loading'; // loading | ready | empty | error
  int _quoteSeq = 0;

  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _city = TextEditingController();
  final _district = TextEditingController();
  final _line = TextEditingController();
  final _apt = TextEditingController();
  final _note = TextEditingController();
  bool _showErrors = false;
  bool _preInfo = false;
  bool _distance = false;
  bool _paying = false;
  String? _payError;
  bool _awaitingReturn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final uid = context.read<AuthController>().user?.id;
    final saved = uid == null ? null : loadSavedAddress(uid);
    if (saved != null) {
      _name.text = saved.recipientName;
      _phone.text = saved.phone;
      _city.text = saved.city;
      _district.text = saved.district;
      _line.text = saved.addressLine;
      _apt.text = saved.apartment;
      _note.text = saved.note;
    }
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in [_name, _phone, _city, _district, _line, _apt, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Tarayıcıdan dönüş: ödeme sonucu sipariş ekranında sunucudan okunur.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_awaitingReturn) return;
    final id = pendingOrderId();
    if (id == null || !mounted) return;
    _awaitingReturn = false;
    context.go('/dashboard/shop/order/$id');
  }

  Future<void> _load() async {
    setState(() => _stage = 'loading');
    try {
      _catalog = await widget.api.products();
      await _requote();
    } catch (_) {
      if (mounted) setState(() => _stage = 'error');
    }
  }

  Future<void> _requote() async {
    final seq = ++_quoteSeq;
    final mapped = ShopCart.instance.toMarketplace(_catalog);
    if (mapped.items.isEmpty) {
      if (mounted) setState(() => _stage = 'empty');
      return;
    }
    try {
      final q = await widget.api.quote(mapped.items);
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = q;
        _missing = mapped.missing;
        _stage = 'ready';
      });
    } catch (_) {
      if (mounted && seq == _quoteSeq) setState(() => _stage = 'error');
    }
  }

  void _setQty(String slug, int qty) {
    ShopCart.instance.setQty(slug, qty);
    _requote();
  }

  ShopAddress get _address => ShopAddress(
        recipientName: _name.text,
        phone: _phone.text,
        city: _city.text,
        district: _district.text,
        addressLine: _line.text,
        apartment: _apt.text,
        note: _note.text,
      );

  Future<void> _pay() async {
    final i18n = I18n.instance;
    final uid = context.read<AuthController>().user?.id;
    setState(() {
      _showErrors = true;
      _payError = null;
    });
    if (uid == null || _address.errors().isNotEmpty || !_preInfo || !_distance) return;
    final items = ShopCart.instance.toMarketplace(_catalog).items;
    if (items.isEmpty) return;
    setState(() => _paying = true);
    try {
      saveAddress(uid, _address);
      final order = await widget.api.checkout(
        userId: uid,
        items: items,
        address: _address,
        idempotencyKey: checkoutKeyFor(items),
      );
      setPendingOrder('${order['id']}');
      _awaitingReturn = true;
      final opened = await shopPaymentOpener(Uri.parse('${order['checkout_url']}'));
      if (!opened) {
        _awaitingReturn = false;
        if (mounted) setState(() => _payError = i18n.t('mobileShop.openFailed'));
      }
    } on ShopException catch (e) {
      const known = {
        'stock_unavailable': 'shop.errStock',
        'payments_unavailable': 'shop.errPaymentsOff',
        'payment_init_failed': 'shop.errPaymentInit',
      };
      final key = known[e.code];
      if (mounted) setState(() => _payError = key != null ? i18n.t(key) : (e.message.isNotEmpty ? e.message : i18n.t('shop.errGeneric')));
    } catch (_) {
      if (mounted) setState(() => _payError = i18n.t('mobileCommon.errors.busy'));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final theme = context.watch<ThemeController>().theme;
    final uid = context.watch<AuthController>().user?.id;
    final quote = _quote;
    final ready = _stage == 'ready' && quote != null;
    final unavailable = ready && (quote['unavailable'] is List) && (quote['unavailable'] as List).isNotEmpty;
    final demo = uid == null || uid == demoUserId;
    return StagePage(
      theme: theme,
      title: i18n.t('shop.checkoutTitle'),
      backTo: '/dashboard/shop',
      bottomBar: ready
          ? PrimaryButton(
              onPressed: (_paying || unavailable || demo) ? null : _pay,
              loading: _paying,
              icon: LucideIcons.lock,
              label: i18n.t('shop.payNow', {'amount': formatMoney(_int(quote['grand_total_minor']), lang: i18n.lang)}),
            )
          : null,
      children: [
        if (_stage == 'loading') ...const [SkeletonCard(lines: 3), SizedBox(height: 10), SkeletonCard(lines: 4)],
        if (_stage == 'empty' || _stage == 'error')
          RCard(
            padding: const EdgeInsets.all(20),
            radius: 22,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(i18n.t(_stage == 'empty' ? 'mobileShop.cartEmpty' : 'shop.errQuote'), style: tx(14, c: Tw.gray600, h: relaxed)),
              const SizedBox(height: 12),
              SecondaryButton(
                onPressed: _stage == 'error' ? _load : () => popOrGo(context, '/dashboard/shop'),
                label: i18n.t(_stage == 'error' ? 'mobileShop.retry' : 'mobileShop.backToShop'),
              ),
            ]),
          ),
        if (ready) ...[
          if (demo) ...[
            NoticeBox(text: i18n.t('mobileShop.demoNotice'), bg: Tw.amber50, border: Tw.amber200, fg: Tw.readable(Tw.amber700), icon: LucideIcons.info),
            const SizedBox(height: 12),
          ],
          for (final sub in (quote['sub_orders'] as List? ?? const [])) ...[_sellerCard(i18n, Map<String, dynamic>.from(sub as Map)), const SizedBox(height: 10)],
          if (_missing.isNotEmpty || unavailable) ...[
            NoticeBox(text: i18n.t('shop.someUnavailable'), bg: Tw.amber50, border: Tw.amber200, fg: Tw.readable(Tw.amber700)),
            const SizedBox(height: 10),
          ],
          _summary(i18n, quote),
          const SizedBox(height: 16),
          _addressCard(i18n),
          const SizedBox(height: 16),
          // Adres yazıldıkça teslimat satırı güncellenir.
          ListenableBuilder(listenable: Listenable.merge([_name, _line, _district, _city]), builder: (context, _) => _preInfoNotes(i18n)),
          const SizedBox(height: 16),
          _consents(i18n, theme),
          if (_payError != null) ...[
            const SizedBox(height: 12),
            NoticeBox(text: _payError!, bg: Tw.red50, border: Tw.red200, fg: Tw.red700, icon: LucideIcons.circleAlert),
          ],
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(LucideIcons.shieldCheck, size: 16, color: Tw.teal700),
            const SizedBox(width: 8),
            Expanded(child: Text('${i18n.t('shop.secureNote')} ${i18n.t('mobileShop.payHint')}', style: tx(12, c: Tw.gray500, h: relaxed))),
          ]),
        ],
      ],
    );
  }

  int _int(Object? v) => v is int ? v : (v is num ? v.toInt() : 0);

  Widget _sellerCard(I18n i18n, Map<String, dynamic> sub) {
    final lang = i18n.lang;
    final fee = _int(sub['delivery_fee_buyer_minor']);
    final bySlug = {for (final p in _catalog) p.offerId: p};
    return RCard(
      padding: const EdgeInsets.all(16),
      radius: 22,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(i18n.t('mobileShop.seller', {'name': '${sub['merchant_name'] ?? ''}'}), style: tx(12.5, w: 7, c: Tw.teal700)),
        if (sellerIdentityLine(sub['seller'], i18n.t('shop.mersis')).isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(sellerIdentityLine(sub['seller'], i18n.t('shop.mersis')), style: tx(11.5, c: Tw.gray500, h: relaxed)),
        ],
        const SizedBox(height: 8),
        for (final it in (sub['items'] as List? ?? const []))
          if (it is Map) _lineRow(i18n, Map<String, dynamic>.from(it), bySlug[it['offer_id']]),
        if (sub['requires_thermal_packaging'] == true) ...[
          const SizedBox(height: 4),
          Text(i18n.t('shop.thermal'), style: tx(12, c: Tw.teal700, h: snug)),
        ],
        const Divider(height: 18),
        Row(children: [
          Expanded(child: Text(i18n.t('shop.delivery'), style: tx(13, c: Tw.gray600))),
          Text(fee > 0 ? formatMoney(fee, lang: lang) : i18n.t('shop.free'), style: tx(13, w: 6, c: Tw.gray900)),
        ]),
      ]),
    );
  }

  Widget _lineRow(I18n i18n, Map<String, dynamic> it, ShopProduct? p) {
    final qty = _int(it['quantity']);
    final slug = p?.slug ?? '${it['slug'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${it['name_tr'] ?? ''}', style: tx(14, w: 6, c: Tw.gray900, h: snug)),
            Text(formatMoney(_int(it['line_gross_minor']), lang: i18n.lang), style: tx(12.5, c: Tw.gray600)),
          ]),
        ),
        IconButton(
          tooltip: i18n.t('store.qtyDecrease'),
          onPressed: slug.isEmpty ? null : () => _setQty(slug, qty - 1),
          icon: Icon(qty <= 1 ? LucideIcons.trash2 : LucideIcons.minus, size: 18),
        ),
        Text('$qty', style: tx(14, w: 7)),
        IconButton(
          tooltip: i18n.t('store.qtyIncrease'),
          onPressed: slug.isEmpty || qty >= ShopCart.maxQty ? null : () => _setQty(slug, qty + 1),
          icon: const Icon(LucideIcons.plus, size: 18),
        ),
      ]),
    );
  }

  Widget _summary(I18n i18n, Map<String, dynamic> q) {
    final lang = i18n.lang;
    Widget row(String label, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(label, style: strong ? tx(15, w: 7) : tx(13.5, c: Tw.gray600))),
            Text(value, style: strong ? heading(22) : tx(13.5, c: Tw.gray900)),
          ]),
        );
    final delivery = _int(q['delivery_total_minor']);
    return RCard(
      padding: const EdgeInsets.all(16),
      radius: 22,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row(i18n.t('shop.subtotal'), formatMoney(_int(q['items_subtotal_minor']), lang: lang)),
        row(i18n.t('shop.delivery'), delivery > 0 ? formatMoney(delivery, lang: lang) : i18n.t('shop.free')),
        const Divider(height: 16),
        row(i18n.t('shop.total'), formatMoney(_int(q['grand_total_minor']), lang: lang), strong: true),
        Text(i18n.t('shop.vatIncluded'), style: tx(11.5, c: Tw.gray500)),
      ]),
    );
  }

  Widget _field(I18n i18n, TextEditingController c, String labelKey, {String? errorField, bool optional = false, TextInputType? type, List<String>? autofill, int lines = 1}) {
    final err = _showErrors && errorField != null ? _address.errors()[errorField] : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(optional ? '${i18n.t(labelKey)} ${i18n.t('shop.optional')}' : i18n.t(labelKey), style: tx(13, w: 6, c: Tw.gray900)),
        const SizedBox(height: 6),
        TextField(
          controller: c,
          keyboardType: type,
          autofillHints: autofill,
          minLines: lines,
          maxLines: lines,
          textCapitalization: type == null ? TextCapitalization.words : TextCapitalization.none,
          onChanged: (_) {
            if (_showErrors) setState(() {});
          },
          decoration: inputDecoration(errorText: err == null ? null : i18n.t(err)),
        ),
      ]),
    );
  }

  Widget _addressCard(I18n i18n) => RCard(
        padding: const EdgeInsets.all(16),
        radius: 22,
        child: AutofillGroup(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(i18n.t('shop.addressTitle'), style: heading(20)),
            const SizedBox(height: 12),
            _field(i18n, _name, 'shop.recipient', errorField: 'recipient', autofill: const [AutofillHints.name]),
            _field(i18n, _phone, 'shop.phone', errorField: 'phone', type: TextInputType.phone, autofill: const [AutofillHints.telephoneNumber]),
            _field(i18n, _city, 'shop.city', errorField: 'city', autofill: const [AutofillHints.addressState]),
            _field(i18n, _district, 'shop.district', errorField: 'district', autofill: const [AutofillHints.addressCity]),
            _field(i18n, _line, 'shop.addressLine', errorField: 'address', type: TextInputType.streetAddress, autofill: const [AutofillHints.streetAddressLine1], lines: 3),
            _field(i18n, _apt, 'shop.apartment', optional: true),
            _field(i18n, _note, 'shop.note', optional: true),
          ]),
        ),
      );

  /// Siparişe özel ön bilgiler (Mesafeli Sözleşmeler Yönetmeliği m.5): onay kutularından önce gösterilir.
  Widget _preInfoNotes(I18n i18n) {
    final a = _address;
    final shipTo = [a.recipientName, a.addressLine, [a.district, a.city].where((x) => x.trim().isNotEmpty).join(' / ')]
        .where((x) => x.trim().isNotEmpty)
        .join(' · ');
    final lines = [
      i18n.t('shop.preInfoShipTo', {'address': shipTo.isEmpty ? i18n.t('shop.preInfoShipToEmpty') : shipTo}),
      i18n.t('shop.preInfoDelivery'),
      i18n.t('shop.preInfoPayment'),
      i18n.t('shop.preInfoWithdrawal'),
      i18n.t('shop.preInfoHygiene'),
      i18n.t('shop.preInfoRecord'),
    ];
    return RCard(
      padding: const EdgeInsets.all(16),
      radius: 22,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(i18n.t('shop.preInfoBoxTitle'), style: tx(14, w: 7, c: Tw.gray900))),
        const SizedBox(height: 6),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('•  ', style: tx(12.5, c: Tw.gray500)),
              Expanded(child: Text(l, style: tx(12.5, c: Tw.gray600, h: relaxed))),
            ]),
          ),
      ]),
    );
  }

  Widget _consents(I18n i18n, RebiTheme theme) {
    Widget item(bool value, ValueChanged<bool> onChanged, String linkKey, String suffixKey, String route) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(value: value, activeColor: theme.primary, onChanged: (v) => setState(() => onChanged(v ?? false))),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(children: [
                  TextLink(i18n.t(linkKey), onTap: () => context.push(route), underline: true, style: tx(13.5, w: 6, c: Tw.teal700)),
                  Text(' ${i18n.t(suffixKey)}', style: tx(13.5, c: Tw.gray900)),
                ]),
              ),
            ),
          ],
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      item(_preInfo, (v) => _preInfo = v, 'shop.preInfoLink', 'shop.preInfoSuffix', '/urun-on-bilgilendirme'),
      item(_distance, (v) => _distance = v, 'shop.distanceLink', 'shop.distanceSuffix', '/urun-mesafeli-satis'),
      if (_showErrors && (!_preInfo || !_distance))
        Padding(padding: const EdgeInsets.only(left: 12), child: Text(i18n.t('shop.errContracts'), style: tx(12, w: 6, c: Tw.red700))),
    ]);
  }
}
