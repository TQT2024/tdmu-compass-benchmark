"""Prospective synthetic evaluation; never imports production scheduling rules.

Stages: lock -> generate -> oracle -> Dart runner -> report.
All cases, including failures and timeouts, remain in the denominator.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import platform
import random
import statistics
import time

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs/benchmark/planner-generalization-20261215'
FAMILIES = ['packing', 'long_chain', 'layered_dag', 'scarce_offerings',
            'corequisite_groups', 'student_preferences']
SEEDS = [2026121531, 2026121532, 2026121533, 2026121534, 2026121535, 2026121536]
SIZES = [8, 16, 32, 64, 96, 128]
HORIZON = 16


def read(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def write(path, value):
    Path(path).write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def sources():
    return {p.relative_to(ROOT).as_posix(): digest(p)
            for p in sorted((ROOT / 'lib').rglob('*.dart'))}


def verify_lock():
    lock = read(OUT / 'protocol.json')
    assert sources() == lock['productionSourceSha256'], 'Production changed after protocol lock'
    for name, expected in lock['evaluationSourceSha256'].items():
        assert digest(ROOT / name) == expected, f'Evaluation changed: {name}'
    return lock


def calendar(case):
    year, term = 2026, case['startSemester']
    result = []
    for slot in range(1, HORIZON + 1):
        result.append({'slot': slot, 'year': year, 'term': term,
                       'key': f'{year}-{year+1}:{term}',
                       'cap': case['summerCap'] if term == 3 else case['mainCap']})
        if term == 1 or (term == 2 and case['summer']):
            term += 1
        else:
            year, term = year + 1, 1
    return result


def domains(case):
    # Raw schema uses offering 1/2 = annual main-term, 3 = any main-term.
    # Every course may be offered in summer, subject to cap and explicit bans.
    terms = calendar(case)
    return {c['id']: [t['slot'] for t in terms
                     if (c['offering'] == 3 or t['term'] == 3 or c['offering'] == t['term'])
                     and not (t['slot'] == 1 and c['id'] in case['deferred'])
                     and not (c['id'] in case['pinned'] and t['slot'] != 1)
                     and t['key'] not in c['unavailable']]
            for c in case['courses']}


def audit(case, assigned, *, complete=True):
    errors = []
    courses = {c['id']: c for c in case['courses']}
    allowed, terms = domains(case), calendar(case)
    if complete and set(assigned) != set(courses):
        errors.append('not_complete')
    if not set(assigned) <= set(courses):
        return errors + ['unknown_id']
    for cid, slot in assigned.items():
        if slot not in allowed[cid]:
            errors.append('domain')
    for t in terms:
        if sum(courses[cid]['credits'] for cid, slot in assigned.items() if slot == t['slot']) > t['cap']:
            errors.append('capacity')
    for parent, child, lag in case['edges']:
        if child in assigned and (parent not in assigned or assigned[parent] + lag > assigned[child]):
            errors.append('precedence')
    # Floor applies to the first main term, except a summer start (same scope as app).
    if case['startSemester'] != 3 and sum(courses[cid]['credits'] for cid, slot in assigned.items()
                                        if slot == 1 and cid in case['debt']) < case['debtFloor']:
        errors.append('debt_floor')
    if any(assigned.get(cid) != 1 for cid in case['pinned']):
        errors.append('pin')
    return sorted(set(errors))


def make_case(rng, family, size, index):
    h = {8: 4, 16: 6, 32: 10, 64: 14, 96: 16, 128: 16}[size]
    summer = size <= 32 and index % 3 == 0 and family != 'packing'
    start = [1, 2, 3][index % 3] if summer else 1 + index % 2
    # Include summer starts, rather than tying them to a branch never reached.
    if summer:
        start = [1, 2, 3][(index // 3) % 3]
    case = {'id': f'{family}_{size}_{index:02d}', 'family': family,
            'size': size, 'group': 'primary' if size <= 64 else 'scalability',
            'cohort': f'D{22 + index % 4}', 'summer': summer, 'startSemester': start,
            'mainCap': 18, 'summerCap': [5, 6, 8][index % 3],
            'courses': [], 'edges': [], 'deferred': [], 'pinned': [],
            'debt': [], 'debtFloor': 0}
    terms = calendar(case)
    credits = [rng.randint(1, 2 if size >= 96 else 4) for _ in range(size)]
    if family == 'packing' and size <= 32:
        credits = [rng.randint(2, 6) for _ in range(size)]
    ids = list(range(1, size + 1))
    rng.shuffle(ids)
    loads = [0] * h
    witness = {}
    for cid, credit in zip(ids, credits):
        candidates = [s for s in range(h)
                      if terms[s]['term'] != 3 or loads[s] + credit <= case['summerCap']]
        lowest = min(loads[s] / (case['summerCap'] if terms[s]['term'] == 3 else 18)
                     for s in candidates)
        chosen = rng.choice([s for s in candidates
                             if loads[s] / (case['summerCap'] if terms[s]['term'] == 3 else 18) == lowest])
        witness[cid] = chosen + 1
        loads[chosen] += credit
    case['mainCap'] = max(6, max(load for load, term in zip(loads, terms) if term['term'] != 3))
    assert case['mainCap'] <= 18
    for cid, credit in zip(ids, credits):
        slot = witness[cid]
        offering = 3
        if family in ('scarce_offerings', 'student_preferences', 'layered_dag'):
            offering = terms[slot - 1]['term']
            if offering == 3:
                offering = rng.randint(1, 3)
        unavailable = []
        if family in ('scarce_offerings', 'student_preferences'):
            unavailable = [t['key'] for t in terms if t['slot'] != slot and rng.random() < 0.35]
        case['courses'].append({'id': cid, 'credits': credit, 'offering': offering,
                                'unavailable': unavailable})
    ordered = sorted(ids, key=lambda cid: (witness[cid], cid))
    edges = set()
    if family == 'long_chain':
        representatives = [next(cid for cid in ordered if witness[cid] == slot)
                           for slot in sorted(set(witness.values()))]
        edges.update((a, b, 1) for a, b in zip(representatives, representatives[1:]))
    if family in ('long_chain', 'layered_dag', 'scarce_offerings', 'student_preferences'):
        for child in ordered:
            earlier = [p for p in ordered if witness[p] < witness[child]]
            for parent in rng.sample(earlier, min(len(earlier), rng.randint(0, 3))):
                edges.add((parent, child, 1))
    if family == 'corequisite_groups':
        for j, child in enumerate(ordered):
            if j and rng.random() < 0.8:
                edges.add((ordered[j - 1], child, 0))
            if j > 2 and rng.random() < 0.3:
                earlier = [p for p in ordered[:j] if witness[p] < witness[child]]
                if earlier:
                    edges.add((rng.choice(earlier), child, 1))
    case['edges'] = sorted(edges)
    case['debt'] = [cid for cid in ids if rng.random() < 0.7]
    if family == 'student_preferences':
        first = [cid for cid in ordered if witness[cid] == 1]
        case['pinned'] = first[:min(2, len(first))]
        case['deferred'] = [cid for cid in ids if witness[cid] != 1 and rng.random() < 0.3]
        first_debt = sum(c['credits'] for c in case['courses']
                         if c['id'] in case['debt'] and witness[c['id']] == 1)
        case['debtFloor'] = first_debt
    case['witness'] = {str(cid): slot for cid, slot in witness.items()}
    assert not audit(case, witness), (case['id'], audit(case, witness))
    return case


def lock_protocol():
    OUT.mkdir(parents=True, exist_ok=True)
    assert not (OUT / 'protocol.json').exists(), 'Never overwrite a locked protocol'
    previous = read(ROOT / 'docs/benchmark/planner-hybrid-certification-20261215.json')
    for name, expected in previous['sourceSha256'].items():
        assert digest(ROOT / name) == expected, name
    paths = ['tools/benchmark/planner_generalization.py',
             'test/features/study_plan/planner_generalization_test.dart']
    write(OUT / 'protocol.json', {
        'lockedUtc': datetime.now(timezone.utc).isoformat(),
        'implementation': previous['implementation'],
        'seedsByFamily': dict(zip(FAMILIES, SEEDS)), 'sizes': SIZES,
        'casesPerFamilyAndSize': {str(n): 15 if n <= 64 else 3 for n in SIZES},
        'plannedCases': 396, 'primaryCases': 360, 'scalabilityCases': 36,
        'horizon': HORIZON, 'plannerWorkBudget': 100000,
        'plannerRepeats': 3, 'cpSatSecondsPerCase': 3, 'cpSatWorkers': 1,
        'cpSatSeed': 2026121530, 'smallEnumerationWorkLimit': 2000000,
        'allGeneratedCasesHaveAuditedFeasibleWitness': True,
        'witnessIsNotPassedToPlannerOrSolver': True,
        'metrics': ['validComplete', 'runtimeCertificate', 'optimalVsCpSat',
                    'absoluteTermGap', 'relativeTermGap', 'latencyMedianP95Max',
                    'deterministicScheduleAndEvidence', 'falseCertificates'],
        'policy': 'No production edits, no seed replacement or case removal. All failures retained. '
                  'Oracle timeouts are unknown, not optimal. Subsequent tuning consumes this evaluation set.',
        'scope': 'Synthetic fixed course set, no elective/replacement selection, capstone milestones, '
                 'external prerequisites, grades, or actual timetable. Feasible witness generation '
                 'does not represent a sampled real student population. No statistical population CI.',
        'productionSourceSha256': sources(),
        'evaluationSourceSha256': {p: digest(ROOT / p) for p in paths},
    })
    print('LOCKED prospective protocol: 396 cases, 6 families, sizes 8..128', flush=True)


def generate():
    lock = verify_lock()
    assert not (OUT / 'inputs.json').exists(), 'Never replace generated evaluation inputs'
    cases = []
    for family, seed in lock['seedsByFamily'].items():
        rng = random.Random(seed)
        for n in lock['sizes']:
            for index in range(lock['casesPerFamilyAndSize'][str(n)]):
                cases.append(make_case(rng, family, n, index))
    assert len(cases) == lock['plannedCases']
    write(OUT / 'inputs.json', {'fixtureOnly': True, 'protocolSha256': digest(OUT / 'protocol.json'),
                               'cases': cases})
    print(f'GENERATED {len(cases)} cases; all witnesses independently audited', flush=True)


def enumerate_small(case, limit):
    allowed, terms = domains(case), calendar(case)
    courses = {c['id']: c for c in case['courses']}
    # Choose a topological ordering independently from the raw lag graph.
    order, remaining = [], set(courses)
    while remaining:
        roots = sorted(cid for cid in remaining if not any(b == cid and a in remaining for a, b, _ in case['edges']))
        assert roots
        order.extend(roots)
        remaining.difference_update(roots)
    work, assigned, best = 0, {}, None
    loads = [0] * HORIZON
    def visit(index, horizon):
        nonlocal work, best
        work += 1
        if work > limit:
            raise TimeoutError
        if index == len(order):
            if not audit(case, assigned):
                best = dict(assigned)
                return True
            return False
        cid = order[index]
        for slot in allowed[cid]:
            if slot > horizon or loads[slot - 1] + courses[cid]['credits'] > terms[slot - 1]['cap']:
                continue
            if any(assigned[a] + lag > slot for a, b, lag in case['edges'] if b == cid):
                continue
            assigned[cid] = slot
            loads[slot - 1] += courses[cid]['credits']
            if visit(index + 1, horizon):
                return True
            loads[slot - 1] -= courses[cid]['credits']
            del assigned[cid]
        return False
    try:
        for h in range(1, HORIZON + 1):
            if visit(0, h):
                return {'status': 'OPTIMAL', 'terms': max(best.values()), 'work': work}
        return {'status': 'INFEASIBLE', 'work': work}
    except TimeoutError:
        return {'status': 'UNKNOWN', 'work': work}


def oracle():
    import ortools
    from ortools.sat.python import cp_model
    lock = verify_lock()
    data = read(OUT / 'inputs.json')
    assert data['protocolSha256'] == digest(OUT / 'protocol.json')
    target = OUT / 'oracle.json'
    assert not target.exists(), 'Never overwrite oracle results'
    results = []
    for index, case in enumerate(data['cases']):
        started = time.perf_counter()
        allowed, terms = domains(case), calendar(case)
        model = cp_model.CpModel()
        x, at = {}, {}
        for c in case['courses']:
            cid = c['id']
            at[cid] = model.new_int_var(1, HORIZON, f't_{cid}')
            for slot in allowed[cid]:
                x[cid, slot] = model.new_bool_var(f'x_{cid}_{slot}')
            model.add(sum(x[cid, slot] for slot in allowed[cid]) == 1)
            model.add(at[cid] == sum(slot * x[cid, slot] for slot in allowed[cid]))
        for parent, child, lag in case['edges']:
            model.add(at[parent] + lag <= at[child])
        for t in terms:
            model.add(sum(c['credits'] * x[c['id'], t['slot']] for c in case['courses']
                          if (c['id'], t['slot']) in x) <= t['cap'])
        if case['startSemester'] != 3:
            model.add(sum(c['credits'] * x[c['id'], 1] for c in case['courses']
                          if c['id'] in case['debt'] and (c['id'], 1) in x) >= case['debtFloor'])
        last = model.new_int_var(1, HORIZON, 'last')
        model.add_max_equality(last, list(at.values()))
        model.minimize(last)
        solver = cp_model.CpSolver()
        solver.parameters.max_time_in_seconds = lock['cpSatSecondsPerCase']
        solver.parameters.num_search_workers = lock['cpSatWorkers']
        solver.parameters.random_seed = lock['cpSatSeed']
        solver.parameters.absolute_gap_limit = 0
        solver.parameters.relative_gap_limit = 0
        status = solver.solve(model)
        feasible = status in (cp_model.OPTIMAL, cp_model.FEASIBLE)
        assigned = {cid: solver.value(var) for cid, var in at.items()} if feasible else {}
        errors = audit(case, assigned) if feasible else []
        assert not errors, (case['id'], errors)
        row = {'id': case['id'], 'status': solver.status_name(status),
               'terms': max(assigned.values()) if feasible else None,
               'bound': solver.best_objective_bound,
               'assignments': {str(k): v for k, v in assigned.items()},
               'elapsedMsIncludingModel': 1000 * (time.perf_counter() - started)}
        if case['size'] == 8:
            row['enumeration'] = enumerate_small(case, lock['smallEnumerationWorkLimit'])
            if row['enumeration']['status'] == 'OPTIMAL' and status == cp_model.OPTIMAL:
                assert row['enumeration']['terms'] == row['terms'], case['id']
        results.append(row)
        if index % 15 == 14 or index == len(data['cases']) - 1:
            print(f'ORACLE {index+1}/{len(data["cases"])} {case["id"]}: {row["status"]}', flush=True)
    write(target, {'inputsSha256': digest(OUT / 'inputs.json'), 'protocolSha256': digest(OUT / 'protocol.json'),
                   'environment': {'python': platform.python_version(), 'ortools': ortools.__version__,
                                   'platform': platform.platform()}, 'results': results})


def percentile(values, q):
    ordered = sorted(values)
    at = (len(ordered) - 1) * q
    return ordered[math.floor(at)] * (1 - at % 1) + ordered[math.ceil(at)] * (at % 1)


def report():
    lock = verify_lock()
    data, ref, app = [read(OUT / name) for name in ['inputs.json', 'oracle.json', 'planner.json']]
    assert ref['inputsSha256'] == digest(OUT / 'inputs.json')
    assert app['implementation'] == lock['implementation']
    refs, apps = ({row['id']: row for row in values['results']} for values in [ref, app])
    assert set(refs) == set(apps) == {c['id'] for c in data['cases']}
    rows = []
    for case in data['cases']:
        a, o = apps[case['id']], refs[case['id']]
        assigned = {int(k): v for k, v in a['assignments'].items()}
        errors = audit(case, assigned)
        if a['duplicates']:
            errors.append('duplicate')
        if a['calendarErrors']:
            errors.append('calendar')
        if assigned and max(assigned.values()) != a['terms']:
            errors.append('term_count')
        if a['unscheduled']:
            errors.append('unscheduled')
        valid = not errors
        gap = a['terms'] - o['terms'] if valid and o['status'] == 'OPTIMAL' else None
        false_proof = a['status'] == 'proven' and (not valid or gap is not None and gap != 0)
        if o['status'] == 'OPTIMAL' and a['lowerBound'] > o['terms']:
            false_proof = True
        rows.append({'id': case['id'], 'family': case['family'], 'size': case['size'],
                     'group': case['group'], 'validComplete': valid, 'auditErrors': errors,
                     'plannerTerms': a['terms'], 'certificate': a['status'],
                     'oracleStatus': o['status'], 'oracleTerms': o['terms'],
                     'termGap': gap, 'relativeGap': gap / o['terms'] if gap is not None else None,
                     'falseCertificateOrBound': false_proof,
                     'latencyMsMedian': statistics.median(a['elapsedMs']),
                     'repeatStable': a['repeatStable'], 'workUnits': a['workUnits'],
                     'smallEnumeration': o.get('enumeration')})
    def summary(group):
        known = [r for r in group if r['termGap'] is not None]
        latencies = [r['latencyMsMedian'] for r in group]
        return {'cases': len(group), 'validComplete': sum(r['validComplete'] for r in group),
                'certificates': dict(Counter(r['certificate'] for r in group)),
                'oracleStatuses': dict(Counter(r['oracleStatus'] for r in group)),
                'oracleOptimalCases': sum(r['oracleStatus'] == 'OPTIMAL' for r in group),
                'validComparedWithOptimalOracle': len(known),
                'matchedOptimal': sum(r['termGap'] == 0 for r in known),
                'termGaps': dict(Counter(str(r['termGap']) for r in known)),
                'meanAbsoluteGap': statistics.mean(r['termGap'] for r in known) if known else None,
                'maxAbsoluteGap': max((r['termGap'] for r in known), default=None),
                'meanRelativeGap': statistics.mean(r['relativeGap'] for r in known) if known else None,
                'falseCertificatesOrBounds': sum(r['falseCertificateOrBound'] for r in group),
                'repeatStable': sum(r['repeatStable'] for r in group),
                'latencyMs': {'median': statistics.median(latencies), 'p95': percentile(latencies, .95),
                              'max': max(latencies)},
                'enumeration': dict(Counter(r['smallEnumeration']['status'] for r in group if r['smallEnumeration']))}
    result = {'checkedUtc': datetime.now(timezone.utc).isoformat(), 'implementation': lock['implementation'],
              'protocolSha256': digest(OUT / 'protocol.json'), 'inputsSha256': digest(OUT / 'inputs.json'),
              'oracleSha256': digest(OUT / 'oracle.json'), 'plannerSha256': digest(OUT / 'planner.json'),
              'productionUnchanged': True, 'overall': summary(rows),
              'byGroup': {g: summary([r for r in rows if r['group'] == g]) for g in ['primary', 'scalability']},
              'byFamily': {f: summary([r for r in rows if r['family'] == f]) for f in FAMILIES},
              'bySize': {str(n): summary([r for r in rows if r['size'] == n]) for n in SIZES},
              'rows': rows}
    write(OUT / 'results.json', result)
    print(json.dumps({k: v for k, v in result.items() if k not in ['rows']}, ensure_ascii=True, indent=2))
    assert not any(r['falseCertificateOrBound'] for r in rows), 'Unsound certificate or bound: see retained results'
    assert all(r['termGap'] is None or r['termGap'] >= 0 for r in rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=['lock', 'generate', 'oracle', 'report', 'verify'])
    stage = parser.parse_args().stage
    {'lock': lock_protocol, 'generate': generate, 'oracle': oracle,
     'report': report, 'verify': verify_lock}[stage]()
