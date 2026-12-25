/// A smart-playlist rule as the editor shows it, and how it maps to the core's
/// [SmartRule]. The core only knows "all rules must match", so there is no "any".
library;

import '../../../../core/bridge/bridge.dart' show SmartRule, SmartRuleField;

enum RuleKind { liked, notPlayedMonths, addedMonths, underMinutes, overMinutes, genre, rating, artist, playedMonths }

/// The core counts days; a month here is 30 of them.
const daysPerMonth = 30;

class RuleDraft {
  const RuleDraft(this.kind, {this.n = 1, this.text = '', this.saved});
  final RuleKind kind;

  /// Months, minutes or stars.
  final int n;

  /// The genre, or part of an artist's name.
  final String text;

  /// The rule as it was stored, until it is changed here: its days may not be
  /// whole months, and saving must not round them.
  final SmartRule? saved;

  RuleDraft withN(int v) => RuleDraft(kind, n: v.clamp(minN(kind), maxN(kind)), text: text);
  RuleDraft withText(String v) => RuleDraft(kind, n: n, text: v);

  static int minN(RuleKind k) => 1;
  static int maxN(RuleKind k) => switch (k) {
        RuleKind.notPlayedMonths || RuleKind.addedMonths || RuleKind.playedMonths => 36,
        RuleKind.underMinutes || RuleKind.overMinutes => 60,
        RuleKind.rating => 5,
        _ => 1,
      };

  static RuleDraft starter(RuleKind k) => RuleDraft(k, n: switch (k) {
        RuleKind.notPlayedMonths => 3,
        RuleKind.addedMonths => 12,
        RuleKind.playedMonths => 1,
        RuleKind.underMinutes => 4,
        RuleKind.overMinutes => 6,
        RuleKind.rating => 4,
        _ => 1,
      });

  bool get hasValue => kind != RuleKind.liked && !needsText;
  bool get needsText => kind == RuleKind.genre || kind == RuleKind.artist;
  bool get isComplete => !needsText || text.trim().isNotEmpty;

  String get unit => switch (kind) {
        RuleKind.notPlayedMonths || RuleKind.addedMonths || RuleKind.playedMonths => n == 1 ? 'month' : 'months',
        RuleKind.underMinutes || RuleKind.overMinutes => n == 1 ? 'minute' : 'minutes',
        RuleKind.rating => n == 1 ? 'star' : 'stars',
        _ => '',
      };

  /// Plain words, e.g. "Not played in 3 months".
  String get label => switch (kind) {
        RuleKind.liked => 'Liked songs',
        RuleKind.notPlayedMonths => 'Not played in $n $unit',
        RuleKind.addedMonths => 'Added in the last $n $unit',
        RuleKind.underMinutes => 'Under $n $unit',
        RuleKind.overMinutes => 'Over $n $unit',
        RuleKind.genre => text.trim().isEmpty ? 'Genre' : 'Genre: ${text.trim()}',
        RuleKind.rating => 'Rated $n $unit or more',
        RuleKind.artist => text.trim().isEmpty ? 'Artist' : 'Artist: ${text.trim()}',
        RuleKind.playedMonths => 'Played in the last $n $unit',
      };

  /// What the kind is called in the "add a rule" list.
  static String kindName(RuleKind k) => switch (k) {
        RuleKind.liked => 'Liked',
        RuleKind.notPlayedMonths => 'Not played for a while',
        RuleKind.addedMonths => 'Added lately',
        RuleKind.underMinutes => 'Shorter than',
        RuleKind.overMinutes => 'Longer than',
        RuleKind.genre => 'Genre',
        RuleKind.rating => 'Rated at least',
        RuleKind.artist => 'Artist',
        RuleKind.playedMonths => 'Played lately',
      };

  SmartRule toRule() => saved ?? switch (kind) {
        RuleKind.liked => const SmartRule(field: SmartRuleField.liked, value: ''),
        RuleKind.notPlayedMonths => SmartRule(field: SmartRuleField.notPlayedWithinDays, value: '${n * daysPerMonth}'),
        RuleKind.addedMonths => SmartRule(field: SmartRuleField.addedWithinDays, value: '${n * daysPerMonth}'),
        RuleKind.underMinutes => SmartRule(field: SmartRuleField.durationUnderS, value: '${n * 60}'),
        RuleKind.overMinutes => SmartRule(field: SmartRuleField.durationOverS, value: '${n * 60}'),
        RuleKind.genre => SmartRule(field: SmartRuleField.genre, value: text.trim()),
        RuleKind.rating => SmartRule(field: SmartRuleField.ratingAtLeast, value: '$n'),
        RuleKind.artist => SmartRule(field: SmartRuleField.artist, value: text.trim()),
        RuleKind.playedMonths => SmartRule(field: SmartRuleField.playedWithinDays, value: '${n * daysPerMonth}'),
      };

  /// The editor's version of a saved rule.
  static RuleDraft fromRule(SmartRule r) {
    final d = _draftOf(r);
    return RuleDraft(d.kind, n: d.n, text: d.text, saved: r);
  }

  static RuleDraft _draftOf(SmartRule r) {
    final v = int.tryParse(r.value.trim()) ?? 0;
    int months(int days) => (days / daysPerMonth).round().clamp(1, 36);
    switch (r.field) {
      case SmartRuleField.liked:
        return const RuleDraft(RuleKind.liked);
      case SmartRuleField.notPlayedWithinDays:
        return RuleDraft(RuleKind.notPlayedMonths, n: months(v));
      case SmartRuleField.addedWithinDays:
        return RuleDraft(RuleKind.addedMonths, n: months(v));
      case SmartRuleField.durationUnderS:
        return RuleDraft(RuleKind.underMinutes, n: (v / 60).round().clamp(1, 60));
      case SmartRuleField.durationOverS:
        return RuleDraft(RuleKind.overMinutes, n: (v / 60).round().clamp(1, 60));
      case SmartRuleField.genre:
        return RuleDraft(RuleKind.genre, text: r.value);
      case SmartRuleField.ratingAtLeast:
        return RuleDraft(RuleKind.rating, n: v.clamp(1, 5));
      case SmartRuleField.artist:
        return RuleDraft(RuleKind.artist, text: r.value);
      case SmartRuleField.playedWithinDays:
        return RuleDraft(RuleKind.playedMonths, n: months(v));
    }
  }
}
