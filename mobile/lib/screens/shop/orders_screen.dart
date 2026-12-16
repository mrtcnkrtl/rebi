import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../core/shop.dart';
import '../../state/auth_controller.dart';
import '../../state/theme_controller.dart';
import '../../ui/brand/palette.dart';
import '../../ui/shell/page_stage.dart';
import '../../ui/tw.dart';
import '../../ui/widgets/app_sheet.dart';
import '../../ui/widgets/common.dart';
import '../../ui/widgets/skeleton.dart';

int _int(Object? v) => v is int ? v : (v is num ? v.toInt() : 0);

class _StageBadge extends StatelessWidget {
  const _StageBadge(this.stage);
  final String stage;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (stage) {
      'failed' || 'auto_cancelled' || 'delivery_failed' => (Tw.red50, Tw.red700),
      'pending' || 'review' || 'dispute_opened' => (Tw.amber50, Tw.readable(Tw.amber700)),
      _ => (Tw.teal50, Tw.teal700),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(context.i18n.t('shop.stage_$stage'), style: tx(11.5, w: 7, c: fg)),
    );
  }
}

/// Sipariş kartı: numara, tarih, tutar, aşama çubuğu ve açılır ayrıntı (satıcı, kalemler, kargo takip).
class OrderCard extends StatelessWidget {
  const OrderCard({super.key, required this.order, this.initiallyExpanded = false, this.onChanged});

  final Map<String, dynamic> order;
  final bool initiallyExpanded;

  /// İade talebi gönderilince listeyi yeniler.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final lang = i18n.lang;
    final stage = orderStage(order);
    final step = stageStep(stage);
    final created = DateTime.tryParse('${order['created_at'] ?? ''}')?.toLocal();
    final subs = (order['sub_orders'] as List? ?? const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    final addr = order['shipping_address_snapshot'] is Map ? Map<String, dynamic>.from(order['shipping_address_snapshot'] as Map) : null;
    final contract = order['sales_contract'] is Map ? Map<String, dynamic>.from(order['sales_contract'] as Map) : null;
    const steps = ['paid', 'preparing', 'in_transit', 'delivered'];
    return RCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      radius: 22,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${order['order_no'] ?? ''}', style: tx(14, w: 7, c: Tw.gray900)),
              if (created != null) Text(DateFormat.yMMMMd(lang.startsWith('en') ? 'en_GB' : 'tr_TR').format(created), style: tx(12, c: Tw.gray500)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            _StageBadge(stage),
            const SizedBox(height: 4),
            Text(formatMoney(_int(order['grand_total_minor']), currency: '${order['currency'] ?? 'TRY'}', lang: lang), style: heading(17)),
          ]),
        ]),
        if (step >= 0) ...[
          const SizedBox(height: 12),
          Semantics(
            label: '${i18n.t('shop.progressLabel')}: ${i18n.t('shop.stage_$stage')}',
            excludeSemantics: true,
            child: Row(children: [
              for (var i = 0; i < steps.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(height: 5, decoration: BoxDecoration(color: i <= step ? Tw.teal700 : Tw.gray200, borderRadius: BorderRadius.circular(9))),
                    const SizedBox(height: 4),
                    Text(i18n.t('shop.stage_${steps[i]}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(10.5, w: 6, c: i <= step ? Tw.gray900 : Tw.gray500)),
                  ]),
                ),
              ],
            ]),
          ),
        ],
        // Kendi Material katmanı: dokunma efekti kartın arka planının altında kalmasın.
        Material(
          type: MaterialType.transparency,
          child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: initiallyExpanded,
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 10),
            title: Text(i18n.t('shop.orderDetails'), style: tx(13, w: 6, c: Tw.teal700)),
            children: [
              for (final sub in subs) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(color: Tw.teal50.withValues(alpha: .5), borderRadius: BorderRadius.circular(14)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(child: Text('${sub['merchant_name'] ?? ''}', style: tx(13, w: 7))),
                      _StageBadge(switch ('${sub['status']}') {
                        'payment_failed' => 'failed',
                        'pending_payment' => 'pending',
                        final s => s,
                      }),
                    ]),
                    const SizedBox(height: 6),
                    for (final it in (sub['items'] as List? ?? const []).whereType<Map>())
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(children: [
                          Expanded(child: Text('${it['quantity']}× ${(it['product_snapshot'] as Map?)?['name_tr'] ?? ''}', style: tx(12.5, c: Tw.gray900))),
                          Text(formatMoney(_int(it['line_gross_minor']), lang: lang), style: tx(12.5, c: Tw.gray600)),
                        ]),
                      ),
                    if (sub['cargo'] is Map && '${(sub['cargo'] as Map)['tracking_number'] ?? ''}'.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      SelectableText(
                        '${i18n.t('shop.tracking')}: ${_carrierName(i18n, '${(sub['cargo'] as Map)['carrier_code'] ?? ''}')} ${(sub['cargo'] as Map)['tracking_number']}',
                        style: tx(12, w: 6, c: Tw.gray900),
                      ),
                    ],
                    if ({'delivered', 'completed'}.contains('${sub['status']}') || (sub['disputes'] as List? ?? const []).isNotEmpty)
                      _ReturnSection(sub: sub, currency: '${order['currency'] ?? 'TRY'}', onChanged: onChanged),
                  ]),
                ),
              ],
              if (addr != null)
                Text('${i18n.t('shop.deliverTo')}: ${addr['recipient_name'] ?? ''} · ${addr['district'] ?? ''} / ${addr['city'] ?? ''}',
                    style: tx(12, c: Tw.gray500)),
              if (contract != null && contract['pre_info'] is Map) ...[
                const SizedBox(height: 8),
                Text(i18n.t('shop.preInfoAccepted', {'date': _acceptedAt(contract['accepted_at'], i18n.lang)}),
                    style: tx(12, w: 6, c: Tw.gray900)),
                for (final p in ((contract['pre_info'] as Map)['packages'] as List? ?? const []))
                  if (p is Map)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text('${i18n.t('shop.soldBy')}: ${sellerIdentityLine(p['seller'], i18n.t('shop.mersis'))}',
                          style: tx(11.5, c: Tw.gray500, h: relaxed)),
                    ),
                const SizedBox(height: 4),
                Wrap(spacing: 12, children: [
                  TextLink(i18n.t('legal.goodsPreInfoTitle'), onTap: () => context.push('/urun-on-bilgilendirme'), underline: true, style: tx(12, w: 6, c: Tw.teal700)),
                  TextLink(i18n.t('legal.goodsDistanceTitle'), onTap: () => context.push('/urun-mesafeli-satis'), underline: true, style: tx(12, w: 6, c: Tw.teal700)),
                ]),
              ],
            ],
          ),
          ),
        ),
      ]),
    );
  }
}

String _acceptedAt(Object? iso, String lang) {
  final d = DateTime.tryParse('${iso ?? ''}');
  if (d == null) return '';
  return DateFormat('d MMMM y HH:mm', lang.startsWith('en') ? 'en_GB' : 'tr_TR').format(d.toLocal());
}

/// Kargo firması adı (çeviride yoksa kod).
String _carrierName(I18n i18n, String code) => i18n.t('panel.carrier_$code', const {}, code);

/// Paketin iade talepleri ve (teslim edilmişse) yeni talep düğmesi.
class _ReturnSection extends StatelessWidget {
  const _ReturnSection({required this.sub, required this.currency, this.onChanged});

  final Map<String, dynamic> sub;
  final String currency;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final lang = i18n.lang;
    final disputes = (sub['disputes'] as List? ?? const []).whereType<Map>().toList();
    final deadline = withdrawalDeadline(sub['delivered_at']);
    final open = deadline == null || deadline.isAfter(DateTime.now());
    final status = '${sub['status']}';
    // Teslim onayından sonra da (ayıplı mal, 2 yıl) bir talep açılabilir; sonuçlanmış talep yeniden açılmaz.
    final canReport = status == 'delivered' || (status == 'completed' && disputes.isEmpty);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final d in disputes)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${i18n.t('shop.reason_${d['reason']}')} · ${i18n.t('shop.returnStatus_${d['status']}')}', style: tx(12, w: 7, c: Tw.gray900)),
              if ((d['photo_count'] is num) && (d['photo_count'] as num) > 0)
                Text(i18n.t('shop.returnPhotoCount', {'count': '${d['photo_count']}'}), style: tx(11.5, c: Tw.gray600)),
              if (d['status'] == 'approved_refund' && (d['refunded_minor'] is num) && (d['refunded_minor'] as num) > 0)
                Text(i18n.t('shop.returnRefunded', {'amount': formatMoney((d['refunded_minor'] as num).toInt(), currency: currency, lang: lang)}),
                    style: tx(11.5, c: Tw.gray600)),
              if ((d['status'] == 'approved_refund' || d['status'] == 'rejected') && '${d['resolution_note'] ?? ''}'.isNotEmpty)
                Text('“${d['resolution_note']}”', style: tx(11.5, c: Tw.gray600)),
              if ({'opened', 'merchant_review', 'admin_arbitration'}.contains(d['status']))
                Text(i18n.t('shop.returnNext'), style: tx(11.5, c: Tw.gray600, h: relaxed)),
              if (d['status'] == 'return_shipping') ...[
                Text(i18n.t('shop.returnShipBack'), style: tx(11.5, c: Tw.gray600, h: relaxed)),
                if ('${d['return_instructions'] ?? ''}'.isNotEmpty)
                  Text('“${d['return_instructions']}”', style: tx(11.5, w: 6, c: Tw.gray900, h: relaxed)),
              ],
            ]),
          ),
        if (canReport) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextLink(i18n.t('shop.returnOpen'), underline: true, style: tx(13, w: 6, c: Tw.teal700), onTap: () => _openForm(context)),
          ),
          if (deadline != null)
            Text(
              open
                  ? i18n.t('shop.returnDeadline', {'date': DateFormat.MMMMd(lang.startsWith('en') ? 'en_GB' : 'tr_TR').format(deadline.toLocal())})
                  : i18n.t('shop.returnDeadlinePassed'),
              style: tx(11.5, c: Tw.gray500, h: relaxed),
            ),
        ],
        if (status == 'completed' && !canReport) Text(i18n.t('shop.returnByEmail'), style: tx(11.5, c: Tw.gray500, h: relaxed)),
      ]),
    );
  }

  void _openForm(BuildContext context) {
    final i18n = I18n.instance;
    AppSheet.show<bool>(
      context,
      title: i18n.t('shop.returnTitle'),
      // Seçim satırlarının dokunma efekti sayfanın renkli zemininde görünsün.
      body: (ctx) => Material(type: MaterialType.transparency, child: ReturnRequestForm(sub: sub)),
    ).then((sent) {
      if (sent == true) onChanged?.call();
    });
  }
}

/// İade/sorun formu (alt sayfada). Gönderilince `true` ile kapanır.
class ReturnRequestForm extends StatefulWidget {
  const ReturnRequestForm({super.key, required this.sub});

  final Map<String, dynamic> sub;

  @override
  State<ReturnRequestForm> createState() => _ReturnRequestFormState();
}

class _ReturnRequestFormState extends State<ReturnRequestForm> {
  String _reason = 'unopened_withdrawal';
  bool _seal = false;
  String? _itemId;
  final _desc = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _desc.dispose();
    super.dispose();
  }

  bool get _withdrawal => _reason == 'unopened_withdrawal';

  /// Yüklenen fotoğraflar: (sunucu yolu, dosya adı).
  final List<(String, String)> _photos = [];
  bool _uploading = false;

  Future<void> _addPhotos() async {
    final uid = context.read<AuthController>().user?.id;
    final left = returnPhotoLimit - _photos.length;
    if (uid == null || left <= 0) return;
    final List<XFile> files;
    try {
      files = await ImagePicker().pickMultiImage(limit: left, imageQuality: 85, maxWidth: 2048);
    } catch (_) {
      return; // izin reddi ya da seçim iptali
    }
    if (files.isEmpty || !mounted) return;
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      for (final f in files.take(left)) {
        final bytes = await f.readAsBytes();
        final path = await const ShopApi().uploadReturnPhoto(uid, '${widget.sub['id']}', bytes, f.name.isEmpty ? 'photo.jpg' : f.name);
        if (mounted) setState(() => _photos.add((path, f.name)));
      }
    } on ShopException catch (e) {
      if (mounted) setState(() => _error = e.message.isEmpty ? I18n.instance.t('shop.returnPhotoFailed') : e.message);
    } catch (_) {
      if (mounted) setState(() => _error = I18n.instance.t('shop.returnPhotoFailed'));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  bool get _windowOpen {
    final d = withdrawalDeadline(widget.sub['delivered_at']);
    return d == null || d.isAfter(DateTime.now());
  }

  bool get _canSend => _withdrawal ? (_seal && _windowOpen) : _desc.text.trim().length >= 10;

  Future<void> _send() async {
    final uid = context.read<AuthController>().user?.id;
    if (uid == null || !_canSend) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await const ShopApi().openReturn(uid, '${widget.sub['id']}',
          reason: _reason,
          hygieneSealIntact: _withdrawal && _seal,
          description: _desc.text.trim(),
          itemId: _itemId,
          photos: _withdrawal ? const [] : [for (final p in _photos) p.$1]);
      if (mounted) Navigator.of(context).pop(true);
    } on ShopException catch (e) {
      if (mounted) setState(() => _error = e.message.isEmpty ? I18n.instance.t('shop.returnFailed') : e.message);
    } catch (_) {
      if (mounted) setState(() => _error = I18n.instance.t('shop.returnFailed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final items = (widget.sub['items'] as List? ?? const []).whereType<Map>().toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      RadioGroup<String>(
        groupValue: _reason,
        onChanged: (v) => setState(() => _reason = v ?? _reason),
        child: Column(children: [
          for (final r in returnReasons)
            RadioListTile<String>(
              value: r,
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeColor: Tw.teal700,
              title: Text(i18n.t('shop.reason_$r'), style: tx(13.5, c: Tw.gray900)),
              subtitle: r == 'unopened_withdrawal' ? Text(i18n.t('shop.reasonWithdrawalHint'), style: tx(11.5, c: Tw.gray500)) : null,
            ),
        ]),
      ),
      if (items.length > 1) ...[
        const SizedBox(height: 6),
        DropdownButtonFormField<String?>(
          initialValue: _itemId,
          decoration: InputDecoration(labelText: i18n.t('shop.returnItem')),
          items: [
            DropdownMenuItem<String?>(value: null, child: Text(i18n.t('shop.returnAllItems'))),
            for (final it in items)
              DropdownMenuItem<String?>(
                value: '${it['id']}',
                child: Text('${it['quantity']}× ${(it['product_snapshot'] as Map?)?['name_tr'] ?? ''}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => _itemId = v),
        ),
      ],
      const SizedBox(height: 8),
      if (_withdrawal) ...[
        CheckboxListTile(
          value: _seal,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: Tw.teal700,
          title: Text(i18n.t('shop.sealIntactConfirm'), style: tx(13.5, c: Tw.gray900)),
          onChanged: (v) => setState(() => _seal = v ?? false),
        ),
        if (!_windowOpen) Text(i18n.t('shop.returnDeadlinePassed'), style: tx(12, c: Tw.red700, h: relaxed)),
        Text(i18n.t('shop.returnShippingNote'), style: tx(12, c: Tw.gray500, h: relaxed)),
      ] else ...[
        TextField(
          controller: _desc,
          minLines: 3,
          maxLines: 5,
          maxLength: 1000,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: i18n.t('shop.returnDescribe'), alignLabelWithHint: true),
        ),
        Text(i18n.t('shop.returnPhotos'), style: tx(12, w: 6, c: Tw.gray900)),
        for (final p in _photos)
          Row(children: [
            Expanded(child: Text(p.$2, overflow: TextOverflow.ellipsis, style: tx(12, c: Tw.gray600))),
            TextLink(i18n.t('shop.returnPhotoRemove'), underline: true, style: tx(12, w: 6, c: Tw.gray500),
                onTap: () => setState(() => _photos.remove(p))),
          ]),
        if (_photos.length < returnPhotoLimit)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _uploading || _busy ? null : _addPhotos,
              icon: _uploading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(LucideIcons.camera, size: 16),
              label: Text(i18n.t('shop.returnPhotoAdd')),
            ),
          ),
        Text(i18n.t('shop.returnPhotoHint', {'count': '$returnPhotoLimit'}), style: tx(11.5, c: Tw.gray500, h: relaxed)),
      ],
      if (_error != null) ...[
        const SizedBox(height: 10),
        NoticeBox(text: _error!, bg: Tw.red50, border: Tw.red200, fg: Tw.red700, icon: LucideIcons.circleAlert),
      ],
      const SizedBox(height: 14),
      PrimaryButton(onPressed: _canSend && !_busy && !_uploading ? _send : null, loading: _busy, label: i18n.t('shop.returnSend')),
    ]);
  }
}

/// Ödeme dönüşü: durum sunucudan okunur; banka onayı yoldaysa birkaç kez yeniden sorulur.
class OrderResultScreen extends StatefulWidget {
  const OrderResultScreen({super.key, required this.orderId, this.api = const ShopApi(), this.pollDelay = const Duration(milliseconds: 2500)});

  final String orderId;
  final ShopApi api;
  final Duration pollDelay;

  @override
  State<OrderResultScreen> createState() => _OrderResultScreenState();
}

class _OrderResultScreenState extends State<OrderResultScreen> {
  Map<String, dynamic>? _order;
  bool _failed = false;
  int _tries = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool manual = false}) async {
    final uid = context.read<AuthController>().user?.id;
    if (uid == null) return;
    if (manual) _tries = 0;
    _timer?.cancel();
    try {
      final o = await widget.api.order(uid, widget.orderId);
      if (!mounted) return;
      setState(() {
        _order = o;
        _failed = false;
      });
      final pay = o['payment_status'];
      if (pay == 'paid') {
        ShopCart.instance.clear();
        forgetCheckoutKey();
        setPendingOrder(null);
      } else if (pay == 'failed') {
        setPendingOrder(null);
      } else if (o['needs_attention'] != true && _tries < 5) {
        _tries++;
        _timer = Timer(widget.pollDelay, _load);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final theme = context.watch<ThemeController>().theme;
    final order = _order;
    final stage = order == null ? null : orderStage(order);
    final head = order == null ? (_failed ? 'unknown' : null) : ({'failed', 'review', 'pending'}.contains(stage) ? stage! : 'paid');
    final (icon, color) = switch (head) {
      'paid' => (LucideIcons.circleCheck, Tw.teal700),
      'failed' => (LucideIcons.circleX, Tw.red700),
      'review' => (LucideIcons.triangleAlert, Tw.readable(Tw.amber700)),
      _ => (LucideIcons.clock, Tw.readable(Tw.amber700)),
    };
    final checkoutUrl = '${order?['checkout_url'] ?? ''}';
    return StagePage(
      theme: theme,
      title: i18n.t('shop.resultTitle'),
      backTo: '/dashboard/shop',
      children: [
        if (head == null)
          const SkeletonCard(lines: 2)
        else
          RCard(
            padding: const EdgeInsets.all(18),
            radius: 22,
            child: Semantics(
              liveRegion: true,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 34, color: color),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(i18n.t('shop.result_$head'), style: heading(21)),
                    const SizedBox(height: 4),
                    Text(i18n.t('shop.resultBody_$head'), style: tx(13, c: Tw.gray600, h: relaxed)),
                  ]),
                ),
              ]),
            ),
          ),
        if (order != null) ...[const SizedBox(height: 12), OrderCard(order: order, initiallyExpanded: true)],
        const SizedBox(height: 16),
        if (head == 'pending' && checkoutUrl.startsWith('http')) ...[
          PrimaryButton(
            onPressed: () => launchUrl(Uri.parse(checkoutUrl), mode: LaunchMode.externalApplication),
            icon: LucideIcons.externalLink,
            label: i18n.t('mobileShop.reopenPayment'),
          ),
          const SizedBox(height: 10),
          SecondaryButton(onPressed: () => _load(manual: true), icon: LucideIcons.refreshCw, label: i18n.t('mobileShop.refresh')),
          const SizedBox(height: 10),
        ],
        if (head == 'failed') ...[
          PrimaryButton(onPressed: () => context.go('/dashboard/shop/checkout'), label: i18n.t('shop.retryPayment')),
          const SizedBox(height: 10),
        ],
        if (head == 'unknown') ...[
          SecondaryButton(onPressed: () => _load(manual: true), icon: LucideIcons.refreshCw, label: i18n.t('mobileShop.retry')),
          const SizedBox(height: 10),
        ],
        SecondaryButton(onPressed: () => context.go('/dashboard/shop/orders'), label: i18n.t('shop.myOrders')),
      ],
    );
  }
}

/// Siparişlerim.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, this.api = const ShopApi()});

  final ShopApi api;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  List<Map<String, dynamic>>? _orders;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = context.read<AuthController>().user?.id;
    if (uid == null) return;
    try {
      final list = await widget.api.orders(uid);
      if (mounted) {
        setState(() {
          _orders = list;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final theme = context.watch<ThemeController>().theme;
    final orders = _orders;
    return StagePage(
      theme: theme,
      title: i18n.t('shop.myOrders'),
      backTo: '/dashboard/shop',
      onRefresh: _load,
      children: [
        if (orders == null && !_failed) ...const [SkeletonCard(lines: 2), SizedBox(height: 10), SkeletonCard(lines: 2)],
        if (_failed)
          NoticeBox(text: i18n.t('shop.errOrders'), bg: Tw.red50, border: Tw.red200, fg: Tw.red700, icon: LucideIcons.wifiOff),
        if (orders != null && orders.isEmpty)
          RCard(
            padding: const EdgeInsets.all(20),
            radius: 22,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(i18n.t('shop.noOrders'), style: tx(14, c: Tw.gray600)),
              const SizedBox(height: 12),
              SecondaryButton(onPressed: () => context.go('/dashboard/shop'), label: i18n.t('mobileShop.backToShop')),
            ]),
          ),
        if (orders != null)
          for (final o in orders) ...[OrderCard(order: o, onChanged: _load), const SizedBox(height: 10)],
        const SizedBox(height: 8),
        Text(i18n.t('mobileShop.helpNote'), style: tx(12.5, c: Tw.gray500, h: relaxed)),
      ],
    );
  }
}
