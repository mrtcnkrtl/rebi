import 'journey_progress.dart';
import 'story_model.dart';

enum SealKind { unit, streak, quests }

/// Bir mühür: ünite bitirme, seri uzunluğu ya da tamamlanan görev sayısı. Kimlik kalıcıdır (`unit:<id>`, `streak:7`,
/// `quests:5`); kural değişse bile kazanılmış mühür ilerlemede durur.
class SealDef {
  const SealDef._(this.id, this.kind, {this.count = 0, this.unit});

  factory SealDef.unit(StoryUnit u) => SealDef._('unit:${u.id}', SealKind.unit, unit: u);
  factory SealDef.streak(int days) => SealDef._('streak:$days', SealKind.streak, count: days);
  factory SealDef.quests(int n) => SealDef._('quests:$n', SealKind.quests, count: n);

  final String id;
  final SealKind kind;
  final int count;
  final StoryUnit? unit;

  /// İkon adı (`journeyIcon`): ünitede son bölümün ikonu, seride alev, görevde hedef.
  String get icon => switch (kind) {
        SealKind.unit => unit!.chapters.isEmpty ? 'leaf' : unit!.chapters.last.icon,
        SealKind.streak => 'flame',
        SealKind.quests => 'target',
      };

  bool earnedBy(JourneyProgress p) => switch (kind) {
        SealKind.unit => unit!.chapters.isNotEmpty && unit!.chapters.every((c) => p.isDone(c.id)),
        SealKind.streak => p.streak >= count,
        SealKind.quests => p.quests.where((q) => q.done).length >= count,
      };
}

/// Seri eşikleri ve görev eşikleri. Ilımlı tutulur: ilk mühür (3 gün) erken gelsin, sonrakiler alışkanlığı ödüllendirsin.
const streakSeals = [3, 7, 30];
const questSeals = [5, 20];

/// Gösterim sırasıyla tüm mühürler: üniteler, seri, görev.
List<SealDef> sealCatalog(Journey j) => [
      for (final u in j.units) SealDef.unit(u),
      for (final d in streakSeals) SealDef.streak(d),
      for (final n in questSeals) SealDef.quests(n),
    ];

/// İlerlemenin yeni hak ettiği mühürleri ekler. Değişiklik yoksa null; varsa (yeni ilerleme, yeni kimlikler).
(JourneyProgress, List<String>)? awardSeals(JourneyProgress p, Journey j) {
  final fresh = [
    for (final s in sealCatalog(j))
      if (!p.seals.contains(s.id) && s.earnedBy(p)) s.id,
  ];
  if (fresh.isEmpty) return null;
  return (p.withSeals([...p.seals, ...fresh]), fresh);
}
