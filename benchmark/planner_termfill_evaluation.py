"""Freeze the term-fill planner, retain the seen sets, test new seeds once."""
from datetime import datetime, timezone
from pathlib import Path
import sys
import shutil
import planner_generalization as base

ROOT = base.ROOT
OUT = ROOT / 'docs/benchmark/planner-termfill-20261216'
SEEDLESS = ROOT / 'docs/benchmark/planner-seedless-20261215'
REPAIR = ROOT / 'docs/benchmark/planner-repair-20261215'
PRIMAL = ROOT / 'docs/benchmark/planner-primal-20261215'
OLD = ROOT / 'docs/benchmark/planner-generalization-20261215'
KINDS = ['regression', 'previousFresh', 'primalFresh', 'seedlessFresh', 'fresh']
NEW_SEEDS = range(2026121671, 2026121677)


def retain(kind, source_inputs, source_oracle):
    (OUT / kind).mkdir(exist_ok=True)
    shutil.copyfile(OUT / 'protocol.json', OUT / kind / 'protocol.json')
    inputs = base.read(source_inputs)
    inputs['protocolSha256'] = base.digest(OUT / kind / 'protocol.json')
    base.write(OUT / kind / 'inputs.json', inputs)
    oracle = base.read(source_oracle)
    oracle['inputsSha256'] = base.digest(OUT / kind / 'inputs.json')
    oracle['protocolSha256'] = base.digest(OUT / kind / 'protocol.json')
    oracle['reusedUnchangedOracleSha256'] = base.digest(source_oracle)
    base.write(OUT / kind / 'oracle.json', oracle)


def lock():
    assert not (OUT / 'protocol.json').exists(), 'Do not overwrite lock'
    OUT.mkdir(parents=True, exist_ok=True)
    p = base.read(SEEDLESS / 'protocol.json')
    for stale in ['productionSourceSha256', 'evaluationSourceSha256']:
        p.pop(stale, None)
    p['lockedUtc'] = datetime.now(timezone.utc).isoformat()
    p['implementation'] = 'hybrid-termfill-2026-12-16'
    p['seedsByFamily'] = dict(zip(base.FAMILIES, NEW_SEEDS))
    p['plannerWorkBudget'] = {
        'proofWorkUnits': 300000, 'improvementWorkUnitsPerStrategy': 75000,
        'improvementStrategies': ['default', 'heaviestFirst', 'termFill'], 'termFillWorkUnits': 150000,
        'note': 'Proof budget unchanged in meaning; the improvement budget is separate and never creates a lower bound unless an exhausted infeasible horizon is found.'}
    p['productionSourceSha256'] = base.sources()
    paths = ['tools/benchmark/planner_termfill_evaluation.py',
             'test/features/study_plan/planner_termfill_evaluation_test.dart',
             'tools/benchmark/planner_generalization.py',
             'test/features/study_plan/planner_generalization_test.dart',
             'test/features/study_plan/planner_generalization_calendar_test.dart']
    p['evaluationSourceSha256'] = {n: base.digest(ROOT / n) for n in paths}
    p['evaluationDesign'] = (
        'Four retained 396-case sets (original, seeds 2026121541-46, 2026121551-56, 2026121561-66) were seen and used '
        'to develop this version. They are regression only. The fresh 396-case set uses seeds 2026121671-76, generated '
        'once after lock, no seed replacement, no case removal, no code edits after observing it. CP-SAT and the planner '
        'are timed back to back on the same machine.')
    p['changesFromPrevious'] = [
        'third upper-bound strategy: fill one term at a time with a memo of failed states; it only finds schedules, '
        'every schedule is rebuilt and validated, and it never raises the lower bound']
    p['scope'] += (' New seeds are the same six generator families, not unseen designs or real students. '
                   'CP-SAT status FEASIBLE is unknown, not optimal.')
    base.write(OUT / 'protocol.json', p)
    for kind in KINDS:
        (OUT / kind).mkdir(exist_ok=True)
        shutil.copyfile(OUT / 'protocol.json', OUT / kind / 'protocol.json')
    retain('regression', OLD / 'inputs.json', OLD / 'oracle.json')
    retain('previousFresh', REPAIR / 'fresh/inputs.json', REPAIR / 'fresh/oracle.json')
    retain('primalFresh', PRIMAL / 'fresh/inputs.json', PRIMAL / 'fresh/oracle.json')
    retain('seedlessFresh', SEEDLESS / 'fresh/inputs.json', SEEDLESS / 'fresh/oracle.json')
    print('LOCKED term fill; retained 4 seen sets; new seeds', list(NEW_SEEDS))


def verify():
    p = base.read(OUT / 'protocol.json')
    assert base.sources() == p['productionSourceSha256'], 'Production changed after term-fill freeze'
    for name, digest in p['evaluationSourceSha256'].items():
        assert base.digest(ROOT / name) == digest, name
    return p


def timing():
    ref = base.read(OUT / 'fresh/oracle.json')['results']
    app = base.read(OUT / 'fresh/planner.json')['results']
    def summary(values):
        return {'median': base.statistics.median(values), 'p95': base.percentile(values, .95),
                'max': max(values), 'totalSeconds': sum(values) / 1000}
    result = {'cases': len(app),
              'plannerDartVmMs': summary([base.statistics.median(r['elapsedMs']) for r in app]),
              'cpSatPythonMsIncludingModel': summary([r['elapsedMsIncludingModel'] for r in ref]),
              'note': 'Same machine, back to back. CP-SAT: one worker, 3 s limit. Planner: median of three runs.'}
    base.write(OUT / 'fresh/timing.json', result)
    print(base.json.dumps(result, indent=2))


if __name__ == '__main__':
    stage = sys.argv[1]
    kind = sys.argv[2] if len(sys.argv) > 2 else 'fresh'
    if stage == 'lock':
        lock()
    elif stage == 'timing':
        timing()
    else:
        assert kind in KINDS
        base.OUT = OUT / kind
        base.verify_lock = verify
        {'verify': verify, 'generate': base.generate, 'oracle': base.oracle, 'report': base.report}[stage]()
