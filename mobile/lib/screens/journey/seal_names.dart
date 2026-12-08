import '../../core/i18n.dart';
import '../../core/story/seals.dart';
import '../../core/story/story_model.dart';

/// Mührün okunur adı: ünitede ünite başlığı, seride "7 günlük seri", görevde "5 görev".
String sealTitle(SealDef d, I18n i18n) => switch (d.kind) {
      SealKind.unit => d.unit!.title,
      SealKind.streak => i18n.t('mobileJourney.seals.streak', {'count': d.count}),
      SealKind.quests => i18n.t('mobileJourney.seals.quests', {'count': d.count}),
    };

/// Kimlikten mühür (içerikte artık olmayan ünite için null).
SealDef? sealById(Journey j, String id) => sealCatalog(j).where((s) => s.id == id).firstOrNull;
