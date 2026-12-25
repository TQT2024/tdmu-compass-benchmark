/// Exhaustive finite-domain feasibility search. Only a fully exhausted tree
/// proves infeasibility; hitting the shared work budget always means unknown.
enum PlannerExactStatus { feasible, infeasible, unknown }

class PlannerExactBudget {
  final int limit;
  int used = 0;
  bool exhausted = false;
  PlannerExactBudget(this.limit);

  bool take() {
    if (used >= limit) {
      exhausted = true;
      return false;
    }
    used++;
    return true;
  }
}

class PlannerExactSearch {
  final List<int> credits;
  final List<int> capacities;

  /// (required course index, dependent index, minimum lag in planning slots).
  final List<(int, int, int)> edges;
  final PlannerExactBudget budget;
  final bool Function(List<int> assignments) accept;
  final List<int>? preferredSlots;

  /// Branch on heavier courses first; only changes search order, never pruning.
  final bool heaviestFirst;

  PlannerExactSearch({
    required this.credits,
    required this.capacities,
    required this.edges,
    required this.budget,
    required this.accept,
    this.preferredSlots,
    this.heaviestFirst = false,
  });

  static bool _single(int mask) => mask != 0 && (mask & (mask - 1)) == 0;
  static int _first(int mask) => (mask & -mask).bitLength;
  static int _count(int mask) {
    var n = 0;
    while (mask != 0) {
      mask &= mask - 1;
      n++;
    }
    return n;
  }

  PlannerExactStatus solve(List<int> initialDomains) => _visit(initialDomains);

  PlannerExactStatus _visit(List<int> source) {
    if (!budget.take()) return PlannerExactStatus.unknown;
    final domains = List<int>.of(source);
    var changed = true;
    while (changed) {
      changed = false;
      for (final mask in domains) {
        if (!budget.take()) return PlannerExactStatus.unknown;
        if (mask == 0) return PlannerExactStatus.infeasible;
      }
      for (final (before, after, lag) in edges) {
        if (!budget.take()) return PlannerExactStatus.unknown;
        final lastBefore = domains[after].bitLength - lag;
        final earliestAfter = _first(domains[before]) + lag;
        final a = lastBefore < 1
            ? 0
            : domains[before] & ((1 << lastBefore) - 1);
        final b = domains[after] & ~((1 << (earliestAfter - 1)) - 1);
        if (a == 0 || b == 0) return PlannerExactStatus.infeasible;
        if (a != domains[before] || b != domains[after]) changed = true;
        domains[before] = a;
        domains[after] = b;
      }
      // Singles and recurring offering pools provide safe capacity cuts.
      final pools = {
        ...domains,
        for (var t = 0; t < capacities.length; t++) 1 << t,
        (1 << capacities.length) - 1,
      };
      for (final pool in pools) {
        var capacity = 0;
        for (var t = 0; t < capacities.length; t++) {
          if (!budget.take()) return PlannerExactStatus.unknown;
          if ((pool & (1 << t)) != 0) capacity += capacities[t];
        }
        var reserved = 0;
        for (var i = 0; i < domains.length; i++) {
          if (!budget.take()) return PlannerExactStatus.unknown;
          if ((domains[i] & ~pool) == 0) reserved += credits[i];
        }
        final spare = capacity - reserved;
        if (spare < 0) return PlannerExactStatus.infeasible;
        for (var i = 0; i < domains.length; i++) {
          if (!budget.take()) return PlannerExactStatus.unknown;
          final mask = domains[i];
          if ((mask & ~pool) != 0 && (mask & pool) != 0 && credits[i] > spare) {
            domains[i] = mask & ~pool;
            changed = true;
          }
        }
      }
    }
    var selected = -1;
    var smallest = capacities.length + 1;
    for (var i = 0; i < domains.length; i++) {
      if (!budget.take()) return PlannerExactStatus.unknown;
      if (_single(domains[i])) continue;
      final size = _count(domains[i]);
      final better = heaviestFirst
          ? selected == -1 ||
                credits[i] > credits[selected] ||
                (credits[i] == credits[selected] && size < smallest)
          : size < smallest ||
                (size == smallest && credits[i] > credits[selected]);
      if (better) {
        selected = i;
        smallest = size;
      }
    }
    if (selected == -1) {
      if (!budget.take()) return PlannerExactStatus.unknown;
      return accept([for (final mask in domains) mask.bitLength])
          ? PlannerExactStatus.feasible
          : PlannerExactStatus.infeasible;
    }
    var choices = domains[selected];
    while (choices != 0) {
      final preferred = preferredSlots == null ? 0 : preferredSlots![selected];
      final preferredBit = preferred > 0 ? 1 << (preferred - 1) : 0;
      final bit = (choices & preferredBit) != 0
          ? preferredBit
          : choices & -choices;
      choices &= ~bit;
      final next = List<int>.of(domains)..[selected] = bit;
      final status = _visit(next);
      if (status != PlannerExactStatus.infeasible) return status;
    }
    return PlannerExactStatus.infeasible;
  }
}
