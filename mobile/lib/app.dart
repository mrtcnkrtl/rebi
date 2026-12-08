import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'core/beta_notice.dart';
import 'core/i18n.dart';
import 'core/notification_ports.dart';
import 'router.dart';
import 'state/auth_controller.dart';
import 'state/store_controller.dart';
import 'state/home_sync_controller.dart';
import 'core/story/journey_remote.dart';
import 'state/journey_controller.dart';
import 'state/notifications_controller.dart';
import 'state/outbox_sync_controller.dart';
import 'state/theme_controller.dart';
import 'ui/tw.dart';

class RebiApp extends StatefulWidget {
  const RebiApp({super.key, this.notifier, this.push, this.journeyRemote});

  /// Yerel bildirim kurucusu; verilmezse bildirimler kapalıdır (web, testler).
  final ReminderNotifier? notifier;

  /// Sunucu push istemcisi (Firebase); verilmezse yalnızca yerel bildirim.
  final PushClient? push;

  /// Cilt yolculuğu senkronu; verilmezse ilerleme yalnızca telefonda kalır (testler).
  final JourneyRemote? journeyRemote;

  @override
  State<RebiApp> createState() => _RebiAppState();
}

class _RebiAppState extends State<RebiApp> with WidgetsBindingObserver {
  late final AuthController _auth = AuthController();
  late final ThemeController _theme = ThemeController(_auth);
  late final HomeSyncController _sync = HomeSyncController(_auth);
  late final StoreController _store = StoreController(_auth);
  late final OutboxSyncController _outbox = OutboxSyncController(_auth);
  late final NotificationsController _notifications = NotificationsController(
    _auth,
    notifier: widget.notifier ?? const UnsupportedNotifier(),
    push: widget.push ?? const NoPushClient(),
    appVersion: _appVersion,
    journey: JourneyController.instance,
  );

  static Future<String?> _appVersion() async {
    try {
      return (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Cilt yolculuğu hesaba senkronlanır (testlerde bağlanmaz: sunucusuz yerel kalır).
    JourneyController.instance.remote ??= widget.journeyRemote;
    // Beta sürüm: "hata çıkabilir" uyarısı bu cihazda daha önce gösterilmediyse kabuktaki kapı açılışta bir kez gösterir.
    betaNoticePending = shouldShowBetaNotice();
    _notifications.openRoute.addListener(_openFromNotification);
    _openFromNotification();
  }

  /// Uygulama öne gelince: bildirim izni, saat dilimi ve sunucu push durumu yeniden denetlenir.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_notifications.onAppResumed());
      unawaited(JourneyController.instance.sync());
    }
  }

  /// Bildirime dokunulunca ilgili ekrana gider (uygulama kapalıyken açıldıysa ilk ekran o olur).
  void _openFromNotification() {
    final route = _notifications.openRoute.value;
    if (route == null) return;
    _notifications.openRoute.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _router.go(route));
  }
  late final GoRouter _router = buildRouter(_auth, splash: true);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    _notifications.dispose();
    _outbox.dispose();
    _sync.dispose();
    _store.dispose();
    _theme.dispose();
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<I18n>.value(value: I18n.instance),
        ChangeNotifierProvider<AuthController>.value(value: _auth),
        ChangeNotifierProvider<ThemeController>.value(value: _theme),
        ChangeNotifierProvider<StoreController>.value(value: _store),
        ChangeNotifierProvider<HomeSyncController>.value(value: _sync),
        ChangeNotifierProvider<OutboxSyncController>.value(value: _outbox),
        ChangeNotifierProvider<NotificationsController>.value(value: _notifications),
      ],
      child: Consumer<I18n>(
        builder: (context, i18n, _) => Selector<ThemeController, ThemeMode>(
          selector: (_, c) => c.mode,
          builder: (context, mode, _) => MaterialApp.router(
            title: 'Rebi',
            debugShowCheckedModeBanner: false,
            routerConfig: _router,
            locale: Locale(i18n.lang),
            supportedLocales: [for (final l in supportedLangs) Locale(l)],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildRebiTheme(Brightness.light),
            darkTheme: buildRebiTheme(Brightness.dark),
            themeMode: mode,
            // Renkler `Tw` üzerinden okunur; mod değişince alt ağaç baştan kurulur ki hepsi yenilensin.
            builder: (context, child) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              Tw.dark = dark;
              return KeyedSubtree(key: ValueKey(dark), child: child ?? const SizedBox.shrink());
            },
          ),
        ),
      ),
    );
  }
}

/// Uygulamanın Material teması. Renkler `Tw` alıcılarından geldiği için hesap sırasında
/// ilgili moda geçilir, sonra eski değer geri konur. [fonts] true ise pakete gömülü Inter kullanılır; testler
/// `flutter test` gömülü yazı tiplerini yüklemediği için false verir.
ThemeData buildRebiTheme(Brightness brightness, {bool fonts = true}) {
  final previous = Tw.dark;
  Tw.dark = brightness == Brightness.dark;
  try {
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: ColorScheme.fromSeed(
        seedColor: Tw.teal600,
        brightness: brightness,
        primary: Tw.teal600,
        surface: Tw.surface,
      ),
      scaffoldBackgroundColor: Tw.background,
      // Sakin dokunma geri bildirimi (parıldayan InkSparkle yerine soluk dalga).
      splashFactory: InkRipple.splashFactory,
      // Web ile aynı yazı tipi: `assets/fonts/InterVariable.ttf` (değişken font; FontWeight `wght` eksenine eşlenir).
      // Arapça gibi Inter'de olmayan yazılar sistem yazı tipine düşer.
      fontFamily: fonts ? 'Inter' : null,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: Tw.gray900, displayColor: Tw.gray900),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Tw.teal600 : Tw.surface),
        side: BorderSide(color: Tw.gray300, width: 1.5),
      ),
      textSelectionTheme: TextSelectionThemeData(cursorColor: Tw.teal500, selectionHandleColor: Tw.teal500),
      dialogTheme: DialogThemeData(
        backgroundColor: Tw.surfaceRaised,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Tw.surfaceRaised,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Tw.teal600 : Tw.gray300),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: Tw.teal600,
        inactiveTrackColor: Tw.gray200,
        thumbColor: Tw.teal600,
        overlayColor: Tw.teal600.withValues(alpha: .12),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: Tw.teal600, linearTrackColor: Tw.gray100),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: Tw.gray900,
        contentTextStyle: tx(14, c: Tw.background),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerColor: Tw.gray100,
    );
  } finally {
    Tw.dark = previous;
  }
}
