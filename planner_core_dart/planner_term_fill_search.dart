import 'planner_exact_search.dart';

/// Fills one term at a time. It only looks for a complete schedule: failing to
/// find one is unknown, never evidence that the horizon is infeasible.
class PlannerTermFillSearch {
  static List<int>? find({
    required List<int> domains,
    required List<int> credits,
    required List<int> capacities,
    required List<(int, int, int)> edges,
    required PlannerExactBudget budget,
    required bool Function(List<int>) accept,
  }) {
    final n = domains.length;
    final before = [for (var i = 0; i < n; i++) <(int, int)>[]];
    final after = [for (var i = 0; i < n; i++) <(int, int)>[]];
    for (final (from, to, lag) in edges) {
      before[to].add((from, lag));
      after[from].add((to, lag));
    }
    final tail = List<int>.filled(n, -1);
    int tailOf(int i) {
      if (tail[i] >= 0) return tail[i];
      tail[i] = 0;
      var longest = 0;
      for (final (next, lag) in after[i]) {
        final length = tailOf(next) + lag;
        if (length > longest) longest = length;
      }
      return tail[i] = longest;
    }

    final rank = List<int>.generate(n, (i) => i)
      ..sort((a, b) {
        var order = domains[a].bitLength.compareTo(domains[b].bitLength);
        if (order != 0) return order;
        order = tailOf(b).compareTo(tailOf(a));
        if (order != 0) return order;
        order = credits[b].compareTo(credits[a]);
        if (order != 0) return order;
        order = after[b].length.compareTo(after[a].length);
        return order != 0 ? order : a.compareTo(b);
      });
    final sequence = <int>[];
    final seen = <int>{};
    void visit(int i) {
      if (!seen.add(i)) return;
      final required = [for (final (from, _) in before[i]) from]
        ..sort((a, b) => rank.indexOf(a).compareTo(rank.indexOf(b)));
      required.forEach(visit);
      sequence.add(i);
    }

    rank.forEach(visit);

    final horizon = capacities.length;
    final later = List<int>.filled(horizon + 1, 0);
    for (var t = horizon - 1; t >= 0; t--) {
      later[t] = later[t + 1] + capacities[t];
    }
    final assigned = List<int>.filled(n, 0);
    final dead = <String>{};
    var total = 0;
    for (final credit in credits) {
      total += credit;
    }

    bool fill(int term, int remaining) {
      if (remaining == 0) return accept(assigned);
      if (term > horizon) return false;
      final key = '$term:${assigned.map((t) => t == 0 ? '0' : '1').join()}';
      if (dead.contains(key)) return false;
      final need = remaining - later[term];
      final bit = 1 << (term - 1);
      bool choose(int position, int load) {
        if (!budget.take()) return false;
        if (position == sequence.length) {
          if (load < need) return false;
          for (var i = 0; i < n; i++) {
            if (assigned[i] == 0 && domains[i].bitLength <= term) return false;
          }
          return fill(term + 1, remaining - load);
        }
        final i = sequence[position];
        if (assigned[i] == 0 &&
            (domains[i] & bit) != 0 &&
            load + credits[i] <= capacities[term - 1] &&
            before[i].every(
              (e) => assigned[e.$1] != 0 && assigned[e.$1] + e.$2 <= term,
            )) {
          assigned[i] = term;
          if (choose(position + 1, load + credits[i])) return true;
          assigned[i] = 0;
          if (budget.exhausted) return false;
        }
        return choose(position + 1, load);
      }

      if (choose(0, 0)) return true;
      if (!budget.exhausted) dead.add(key);
      return false;
    }

    return fill(1, total) ? assigned : null;
  }
}
