import 'dart:math' as math;

import 'mascot_mood.dart';
import 'story_model.dart';

/// Oyuncunun bir beat'e verdiği cevabın sonucu.
class BeatOutcome {
  const BeatOutcome({required this.correct, required this.reply, required this.mood});

  /// Bilgi sorusunda doğru mu; puanlanmayan beat'te null.
  final bool? correct;

  /// Rebi'nin cevabı (seçeneğe özel ya da beat'in açıklaması).
  final String? reply;
  final MascotMood mood;
}

/// Bölüm bittiğinde kayda geçecek özet.
class ChapterResult {
  const ChapterResult({
    required this.chapterId,
    required this.graded,
    required this.correct,
    required this.answers,
    required this.acceptedQuests,
  });

  final String chapterId;
  final int graded;
  final int correct;

  /// `ask` beat'lerinin cevapları (anahtar → seçenek kimliği).
  final Map<String, String> answers;
  final List<String> acceptedQuests;

  bool get perfect => graded > 0 && correct == graded;

  /// Kazanılan yaprak: bölüm 10, kusursuzsa +5.
  int get leaves => JourneyRules.chapterLeaves + (perfect ? JourneyRules.perfectBonus : 0);
}

class JourneyRules {
  JourneyRules._();

  static const chapterLeaves = 10;
  static const perfectBonus = 5;
  static const questLeaves = 10;
  static const weeklyGoal = 3;
}

/// Bir bölümün oynatılması: saf durum makinesi (arayüzsüz, testlenebilir). Oyuncu her etkileşimli beat'te önce cevap verir
/// ([choose], [submitOrder], [answerQuest]); cevap "açığa çıkınca" [canAdvance] olur ve [advance] sonrakine geçer.
/// Yanlış cevap cezalandırılmaz: açıklama gösterilir, oyuncu devam eder (yalnızca kusursuzluk bonusu kaçar).
class StorySession {
  /// [known] önceki bölümlerde verilen kişisel cevaplar (koşullu beat'ler için); bu bölümde verilenler onların üstüne yazar.
  StorySession(this.chapter, {math.Random? random, this._known = const {}}) : _random = random ?? math.Random() {
    _index = _nextVisible(-1) ?? 0;
  }

  final StoryChapter chapter;
  final math.Random _random;
  final Map<String, String> _known;

  Map<String, String> get _all => {..._known, ..._answers};

  bool _visible(int i) => chapter.beats[i].when?.matches(_all) ?? true;

  int? _nextVisible(int from) {
    for (var i = from + 1; i < chapter.beats.length; i++) {
      if (_visible(i)) return i;
    }
    return null;
  }

  int _index = 0;
  BeatOutcome? _outcome;
  String? _selected;
  int _correct = 0;
  final Map<String, String> _answers = {};
  final List<String> _quests = [];
  List<String>? _shuffled;

  int get index => _index;
  StoryBeat get beat => chapter.beats[_index];
  bool get isLast => _nextVisible(_index) == null;
  bool get finished => _finished;
  bool _finished = false;

  /// Bu beat'te verilen cevabın sonucu (henüz cevap yoksa null).
  BeatOutcome? get outcome => _outcome;

  /// Seçilen seçeneğin kimliği (choice/ask/quest).
  String? get selected => _selected;

  /// İlerleme çubuğu: tamamlanan beat'lerin oranı (0…1).
  double get progress => (_index + (canAdvance ? 1 : 0)) / chapter.beats.length;

  /// Şu anki beat geçilebilir mi (etkileşimsizse hep; etkileşimliyse cevaptan sonra).
  bool get canAdvance => !beat.interactive || _outcome != null;

  /// Rebi'nin şu anki ruh hâli: cevaptan sonra cevaba göre, önce beat'inki.
  MascotMood get mood => _outcome?.mood ?? beat.mood;

  /// Sıralama beat'inde oyuncuya gösterilen karışık adımlar (doğru sırayla başlamaz).
  List<String> get shuffledSteps {
    final steps = beat.steps;
    if (_shuffled != null) return _shuffled!;
    var list = [...steps];
    for (var tries = 0; tries < 6; tries++) {
      list.shuffle(_random);
      if (!_sameOrder(list, steps)) break;
    }
    if (_sameOrder(list, steps)) list = [...steps.reversed];
    return _shuffled = list;
  }

  static bool _sameOrder(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// choice / ask: bir seçenek seçildi. İkinci kez çağrı yok sayılır (cevap kilitlidir).
  BeatOutcome? choose(String optionId) {
    if (_outcome != null) return _outcome;
    final b = beat;
    if (b.type != BeatType.choice && b.type != BeatType.ask) return null;
    final option = b.options.where((o) => o.id == optionId).firstOrNull;
    if (option == null) return null;
    _selected = optionId;
    if (b.type == BeatType.ask) {
      if (b.key != null) _answers[b.key!] = optionId;
      return _outcome = BeatOutcome(correct: null, reply: option.reply ?? b.explain, mood: MascotMood.happy);
    }
    if (!b.graded) {
      return _outcome = BeatOutcome(correct: null, reply: option.reply ?? b.explain, mood: MascotMood.happy);
    }
    if (option.correct) _correct++;
    return _outcome = BeatOutcome(
      correct: option.correct,
      reply: option.reply ?? b.explain,
      mood: option.correct ? MascotMood.cheer : MascotMood.concerned,
    );
  }

  /// order: oyuncunun dizdiği sıra.
  BeatOutcome? submitOrder(List<String> order) {
    if (_outcome != null) return _outcome;
    if (beat.type != BeatType.order || order.length != beat.steps.length) return null;
    final ok = _sameOrder(order, beat.steps);
    if (ok) _correct++;
    return _outcome = BeatOutcome(correct: ok, reply: beat.explain, mood: ok ? MascotMood.cheer : MascotMood.concerned);
  }

  /// quest: görevi kabul etti mi.
  BeatOutcome? answerQuest({required bool accept}) {
    if (_outcome != null) return _outcome;
    if (beat.type != BeatType.quest) return null;
    _selected = accept ? 'accept' : 'later';
    if (accept && beat.questId != null) _quests.add(beat.questId!);
    return _outcome = BeatOutcome(correct: null, reply: null, mood: accept ? MascotMood.celebrate : MascotMood.happy);
  }

  /// Sonraki beat'e geçer; son beat'te bölümü bitirir. Geçilemiyorsa false.
  bool advance() {
    if (!canAdvance || _finished) return false;
    if (isLast) {
      _finished = true;
      return true;
    }
    _index = _nextVisible(_index)!;
    _outcome = null;
    _selected = null;
    _shuffled = null;
    return true;
  }

  ChapterResult get result => ChapterResult(
        chapterId: chapter.id,
        graded: chapter.gradedCount,
        correct: _correct,
        answers: Map.unmodifiable(_answers),
        acceptedQuests: List.unmodifiable(_quests),
      );
}
