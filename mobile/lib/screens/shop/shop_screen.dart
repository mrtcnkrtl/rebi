import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../core/haptics.dart';
import '../../core/i18n.dart';
import '../../core/shop.dart';
import '../../state/theme_controller.dart';
import '../../ui/brand/palette.dart';
import '../../ui/shell/page_stage.dart';
import '../../ui/tw.dart';
import '../../ui/widgets/app_sheet.dart';
import '../../ui/widgets/common.dart';
import '../../ui/widgets/skeleton.dart';

/// Mağaza (web: `/magaza`). Ürün, fiyat ve stok pazaryerinden; sepet cihazda. Ödeme tarayıcıda (iyzico).
class ShopScreen extends StatefulWidget {
  const ShopScreen({super.key, this.api = const ShopApi()});

  final ShopApi api;

  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> {
  List<ShopProduct>? _products;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final list = await widget.api.products();
      if (mounted) setState(() => _products = list);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _add(ShopProduct p) {
    Haptics.selection();
    ShopCart.instance.add(p.slug);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(I18n.instance.t('mobileShop.added', {'product': p.name(I18n.instance.lang)})),
        duration: const Duration(seconds: 2),
        action: SnackBarAction(label: I18n.instance.t('mobileShop.toCart'), onPressed: () => context.push('/dashboard/shop/checkout')),
      ));
  }

  void _details(ShopProduct p) {
    final i18n = I18n.instance;
    final lang = i18n.lang;
    AppSheet.show<void>(
      context,
      title: p.name(lang),
      subtitle: p.sizeLabel,
      body: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(formatMoney(p.priceMinor ?? 0, currency: p.currency, lang: lang), style: heading(26)),
          const SizedBox(height: 4),
          Text(i18n.t('store.priceLabel'), style: tx(11.5, w: 6, c: Tw.gray500)),
          if (p.summary(lang) != null) ...[
            const SizedBox(height: 14),
            Text(p.summary(lang)!, style: tx(14, c: Tw.gray600, h: relaxed)),
          ],
          const SizedBox(height: 14),
          if (p.sellerName.isNotEmpty) Text(i18n.t('mobileShop.seller', {'name': p.sellerName}), style: tx(13, c: Tw.gray600)),
          if (p.tempSensitive) ...[
            const SizedBox(height: 6),
            Text(i18n.t('shop.thermal'), style: tx(12.5, c: Tw.teal700, h: snug)),
          ],
          const SizedBox(height: 18),
          PrimaryButton(
            onPressed: p.purchasable
                ? () {
                    Navigator.of(ctx).pop();
                    _add(p);
                  }
                : null,
            icon: LucideIcons.shoppingBag,
            label: p.purchasable ? i18n.t('mobileShop.add') : i18n.t('mobileShop.outOfStock'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final theme = context.watch<ThemeController>().theme;
    return ListenableBuilder(
      listenable: Listenable.merge([ShopCart.instance, I18n.instance]),
      builder: (context, _) {
        final count = ShopCart.instance.count;
        final pending = pendingOrderId();
        return StagePage(
          theme: theme,
          title: i18n.t('mobileShop.title'),
          subtitle: i18n.t('mobileShop.subtitle'),
          backTo: '/dashboard/shelf',
          onRefresh: _load,
          trailing: IconButton(
            tooltip: i18n.t('shop.myOrders'),
            onPressed: () => context.push('/dashboard/shop/orders'),
            icon: const Icon(LucideIcons.receipt),
          ),
          bottomBar: count == 0
              ? null
              : PrimaryButton(
                  onPressed: () => context.push('/dashboard/shop/checkout'),
                  icon: LucideIcons.shoppingBag,
                  label: i18n.t('mobileShop.cartBar', {'count': count}),
                ),
          children: [
            if (pending != null) ...[
              NoticeBox(
                text: i18n.t('mobileShop.pendingBanner'),
                bg: Tw.amber50,
                border: Tw.amber200,
                fg: Tw.readable(Tw.amber700),
                icon: LucideIcons.clock,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextLink(
                  i18n.t('mobileShop.pendingCheck'),
                  onTap: () => context.push('/dashboard/shop/order/$pending'),
                  style: tx(13, w: 6, c: Tw.teal700),
                ),
              ),
              const SizedBox(height: 10),
            ],
            ..._body(i18n, theme),
          ],
        );
      },
    );
  }

  List<Widget> _body(I18n i18n, RebiTheme theme) {
    final products = _products;
    if (products == null) {
      if (_failed) {
        return [
          RCard(
            padding: const EdgeInsets.all(14),
            radius: 20,
            child: Row(children: [
              Icon(LucideIcons.wifiOff, size: 18, color: Tw.amber600),
              const SizedBox(width: 10),
              Expanded(child: Text(i18n.t('mobileShop.loadFailed'), style: tx(13, c: Tw.gray600))),
              TextLink(i18n.t('mobileShop.retry'), onTap: _load, style: tx(13, w: 6, c: Tw.teal700)),
            ]),
          ),
        ];
      }
      return const [SkeletonCard(lines: 2), SizedBox(height: 10), SkeletonCard(lines: 2), SizedBox(height: 10), SkeletonCard(lines: 2)];
    }
    if (products.isEmpty) {
      return [
        RCard(
          padding: const EdgeInsets.all(22),
          radius: 22,
          child: Text(i18n.t('mobileShop.empty'), textAlign: TextAlign.center, style: tx(14, c: Tw.gray600, h: relaxed)),
        ),
      ];
    }
    final lines = ShopCart.instance.lines;
    return [
      for (final p in products) ...[_card(i18n, theme, p, lines[p.slug] ?? 0), const SizedBox(height: 10)],
    ];
  }

  Widget _card(I18n i18n, RebiTheme theme, ShopProduct p, int inCart) {
    final lang = i18n.lang;
    return Semantics(
      button: true,
      label: p.name(lang),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _details(p),
        child: RCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          radius: 22,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name(lang), style: tx(15, w: 7, c: Tw.gray900, h: snug)),
                    if ((p.sizeLabel ?? '').isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(p.sizeLabel!, style: tx(12, c: Tw.gray500)),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      p.purchasable ? formatMoney(p.priceMinor!, currency: p.currency, lang: lang) : i18n.t('mobileShop.outOfStock'),
                      style: tx(15, w: 7, c: p.purchasable ? Tw.teal700 : Tw.gray500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (inCart > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: Tw.teal50, borderRadius: BorderRadius.circular(999)),
                  child: Text(i18n.t('mobileShop.inCart', {'count': inCart}), style: tx(12.5, w: 7, c: Tw.teal700)),
                )
              else
                IconButton.filled(
                  tooltip: i18n.t('mobileShop.add'),
                  onPressed: p.purchasable ? () => _add(p) : null,
                  style: IconButton.styleFrom(backgroundColor: theme.primary, foregroundColor: Colors.white),
                  icon: const Icon(LucideIcons.plus, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
