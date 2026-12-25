"""Verify all 396 synthetic schedules independently using Python stdlib only.

Usage:
    python benchmark/verify_results.py
"""
from __future__ import annotations

import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
DATA = HERE / 'data' / 'fresh'
sys.path.insert(0, str(HERE))

from planner_generalization import audit  # noqa: E402


def main() -> int:
    inputs = json.loads((DATA / 'inputs.json').read_text(encoding='utf-8'))['cases']
    oracle_rows = {
        r['id']: r
        for r in json.loads((DATA / 'oracle.json').read_text(encoding='utf-8'))['results']
    }
    planner_rows = json.loads((DATA / 'planner.json').read_text(encoding='utf-8'))['results']
    timing = json.loads((DATA / 'timing.json').read_text(encoding='utf-8'))

    if len(inputs) != 396 or len(planner_rows) != 396:
        print(f'ERROR: expected 396 cases, got inputs={len(inputs)}, planner={len(planner_rows)}')
        return 1

    planner_by_id = {r['id']: r for r in planner_rows}
    valid_complete = 0
    optimal = 0
    proven = 0
    false_certs = 0
    failures = []

    for case in inputs:
        cid = case['id']
        prow = planner_by_id[cid]
        orow = oracle_rows[cid]
        assigned = {int(k): int(v) for k, v in prow['assignments'].items()}
        errors = audit(case, assigned, complete=True)
        if prow['unscheduled'] == 0 and not prow['duplicates'] and not prow['calendarErrors'] and not errors:
            valid_complete += 1
        else:
            failures.append((cid, errors, prow['unscheduled']))

        opt_terms = int(orow['terms'])
        got_terms = int(prow['terms'])
        if got_terms == opt_terms:
            optimal += 1
        if prow['status'] == 'proven':
            proven += 1
            if got_terms != opt_terms or int(prow['lowerBound']) > opt_terms:
                false_certs += 1

    pct_opt = optimal * 100.0 / len(inputs)
    p_vm = timing['plannerDartVmMs']
    p_cp = timing['cpSatPythonMsIncludingModel']

    print('=== TDMU Compass Synthetic Benchmark Independent Verification ===')
    print(f'Total cases          : {len(inputs)}')
    print(f'Valid & complete     : {valid_complete}/{len(inputs)}')
    print(f'Optimal vs CP-SAT    : {optimal}/{len(inputs)} ({pct_opt:.1f}%)')
    print(f'Proven certificates  : {proven}/{proven} valid (false certificates: {false_certs})')
    print(
        f'Dart VM latency (ms) : median={p_vm["median"]:.3f}, p95={p_vm["p95"]:.3f}, max={p_vm["max"]:.3f}'
    )
    print(
        f'CP-SAT latency (ms)  : median={p_cp["median"]:.3f}, p95={p_cp["p95"]:.3f}, max={p_cp["max"]:.3f} (incl. model build)'
    )
    if failures:
        print(f'FAILURES ({len(failures)}): {failures[:5]}')
        return 1
    if false_certs > 0:
        return 1
    print('VERIFICATION PASSED.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
