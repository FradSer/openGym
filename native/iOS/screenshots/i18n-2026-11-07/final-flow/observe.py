"""Observe a UI-authored English QA workout; never seed or clean training data."""
import hashlib
import json
import re
import struct
import subprocess
import time
from datetime import datetime, timezone
from pathlib import Path
from baseline_contract import validate_baseline, protected_records_unchanged
from ready_path_contract import qa_runner_container_from_ready, find_qa_app_container

ROOT = Path('/tmp/opengym-i18n-20261106/full-flow-en-verified')
config = json.loads((ROOT / 'full-flow-config.json').read_text())
DEVICE = config['device']
assert DEVICE == 'E8F02659-5D5C-4193-8864-71AF6612DA71', 'Independent i18n QA Duo only'
assert config['routineName'] == 'i18n QA EN Verified C492F6A1'
assert config.get('selectorCompatibilityVerified') is True, 'Root must resolve and verify the existing English UI selectors before running'
assert isinstance(config['baselineSHA256'], str) and re.fullmatch(r'[0-9a-f]{64}', config['baselineSHA256']), 'Root must freeze the actual QA baseline SHA before running'
before_raw = (ROOT / config['baselineFile']).read_bytes()
assert hashlib.sha256(before_raw).hexdigest() == config['baselineSHA256']
assert json.loads((ROOT / 'baseline.json').read_text())[DEVICE]['sha256'] == config['baselineSHA256']
baseline_state = json.loads(before_raw)
baseline = baseline_state['backup']
assert baseline_state['format'] == 'opengym-native-v1'
assert baseline.get('unit', 'kg') == 'kg', 'Fixed-load validation requires kg without changing units'
assert baseline.get('lang') == 'en', 'Root must capture the baseline after the language-switch test leaves English selected'
baseline_routines, baseline_workouts = validate_baseline(baseline_state)
assert baseline.get('active') is None, 'Never test over an active workout'
assert not (ROOT / 'observer-results.json').exists(), 'Preserve prior receipts; use a fresh run directory/name after a consumed attempt'
records: list[dict] = []
seen: set[str] = set()
routine_id: str | None = None
workout_id: str | None = None
routine_snapshot: dict | None = None
phase_order = ('plan-saved', 'active-one-set', 'active-resumed', 'training-saved',
               'history-review', 'stats-review', 'home-review', 'final-persisted')


def capture(ready_path: Path) -> bool:
    global routine_id, workout_id, routine_snapshot
    qa_runner_container_from_ready(ready_path)  # Reject non-QA/noncanonical paths before reading even the ready file.
    ready = json.loads(ready_path.read_text())
    phase = ready['phase']
    token = ready['token']
    entry: dict = {'phase': phase, 'routineName': ready['routineName'],
                   'observedAt': datetime.now(timezone.utc).isoformat()}
    error: str | None = None
    try:
        assert ready['routineName'] == config['routineName'], 'Gate belongs to another run'
        assert len(records) < len(phase_order) and phase == phase_order[len(records)], 'Unexpected, duplicate or out-of-order gate'
        qa_runner_container_from_ready(ready_path, token)
        container = find_qa_app_container()
        raw = (container / 'Library/Application Support/OpenGymNative/training.json').read_bytes()
        (ROOT / (phase + '.training.json')).write_bytes(raw)
        state = json.loads(raw)
        backup = state['backup']
        assert state['format'] == 'opengym-native-v1'
        assert {k: v for k, v in baseline_state.items() if k not in {'backup', 'restDeadline'}} == {
            k: v for k, v in state.items() if k not in {'backup', 'restDeadline'}
        }, 'Unrelated outer store metadata changed'
        baseline_weights = baseline.get('exWeights') or {}
        current_weights = backup.get('exWeights') or {}
        assert {k: v for k, v in baseline_weights.items() if k != '0025'} == {
            k: v for k, v in current_weights.items() if k != '0025'
        }, 'Unrelated exercise weights changed'
        allowed = {'active', 'routines', 'workouts', 'exWeights', 'nativeSetTimer'}
        assert {k: v for k, v in baseline.items() if k not in allowed} == {
            k: v for k, v in backup.items() if k not in allowed
        }, 'Unrelated state, language preference or scheduling changed'
        assert backup.get('lang') == 'en', 'Training must preserve the selected English preference'
        current_routines, current_workouts = protected_records_unchanged(backup, baseline_routines, baseline_workouts)
        routines = [r for r in current_routines.values() if r.get('name') == ready['routineName']]
        assert len(routines) == 1 and len(current_routines) == 4, 'New QA routine must exist exactly once alongside all three protected routines'
        routine = routines[0]
        assert routine['id'] not in baseline_routines, 'The new routine reused a protected ID'
        assert set(current_routines) == set(baseline_routines) | {routine['id']}
        assert len(routine['ex']) == 1
        prescription = routine['ex'][0]
        assert prescription['id'] == '0025' and prescription['mode'] == 'reps'
        assert prescription['sets'] == 3 and prescription['reps'] == 10 and prescription['weight'] == 20
        assert routine.get('prog') == 'off', 'The fixed-load fixture must explicitly disable progression'
        if routine_id is None:
            routine_id = routine['id']; routine_snapshot = routine
        assert routine['id'] == routine_id and routine == routine_snapshot, 'The workout rewrote its source plan'
        qa_workouts = [w for w in current_workouts.values() if w.get('name') == ready['routineName']]
        assert len(qa_workouts) <= 1, 'Duplicate new QA workout'
        active = backup.get('active')
        qa = active if phase.startswith('active-') else (qa_workouts[0] if qa_workouts else None)
        if phase == 'plan-saved':
            assert active is None and not qa_workouts
            assert set(current_workouts) == set(baseline_workouts), 'Plan creation must retain only both protected history records'
        else:
            assert qa is not None, 'No QA workout at checkpoint'
            if workout_id is None: workout_id = qa['id']
            assert qa['id'] == workout_id and qa['name'] == ready['routineName']
            assert qa['id'] not in baseline_workouts, 'New workout reused a protected ID'
            assert qa['d'] == datetime.now().astimezone().strftime('%Y-%m-%d')
            assert qa.get('routineId') == routine_id and qa.get('routineIds') == [routine_id]
            assert len(qa['entries']) == 1 and qa['entries'][0]['id'] == '0025'
            sets = qa['entries'][0]['sets']
            assert len(sets) == 3 and all(s.get('w') == 20 and s.get('r') == 10 for s in sets)
            done = [s for s in sets if s.get('done') is True]
            start = qa['start']
            assert all(s.get('at', 0) >= start for s in done)
            if phase.startswith('active-'):
                assert active['id'] == workout_id and len(done) == 1 and not qa_workouts
                assert set(current_workouts) == set(baseline_workouts), 'Active training must not alter or append history'
                if phase == 'active-resumed':
                    prior = next(r for r in records if r['phase'] == 'active-one-set')
                    assert qa == prior['workout'], 'Active workout changed during process restart'
                    assert state.get('restDeadline') == prior['restDeadline'], 'Rest deadline changed during process restart'
            else:
                assert active is None and len(done) == 3 and len(qa_workouts) == 1 and len(current_workouts) == 3
                assert set(current_workouts) == set(baseline_workouts) | {qa['id']}, 'Saved history may append only the one new QA workout'
                assert sum(s.get('done') is True for w in current_workouts.values() for e in w['entries'] for s in e['sets']) == 9, 'Exactly nine saved completed sets are required'
                assert sum(w['d'] == datetime.now().astimezone().strftime('%Y-%m-%d') for w in current_workouts.values()) == 3, 'Exactly three workouts today are required'
                assert qa['end'] >= start and all(s['at'] <= qa['end'] for s in done)
                assert sum(s['w'] * s['r'] for s in done) == 600 and qa['vol'] == 600
                assert state.get('restDeadline') is None and backup.get('nativeSetTimer') is None
                if phase != 'training-saved':
                    saved = next(r['workout'] for r in records if r['phase'] == 'training-saved')
                    assert qa == saved, 'Review or second cold restart changed the saved workout'
        entry.update({'routine': routine, 'workout': qa, 'selectedLanguage': backup.get('lang'),
                      'protectedRoutineIDs': sorted(baseline_routines),
                      'protectedWorkoutIDs': sorted(baseline_workouts),
                      'protectedRecordsUnchanged': True,
                      'trainingFileSHA256': hashlib.sha256(raw).hexdigest(),
                      'restDeadline': state.get('restDeadline'),
                      'totalWorkouts': len(backup.get('workouts', [])),
                      'totalRoutines': len(backup.get('routines', [])),
                      'exerciseWeights': backup.get('exWeights'),
                      'nativeSetTimer': backup.get('nativeSetTimer')})
        png = ROOT / (phase + '.png')
        subprocess.run(['xcrun', 'simctl', 'io', DEVICE, 'screenshot', '--display=1', str(png)],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
        blob = png.read_bytes(); assert blob[:8] == b'\x89PNG\r\n\x1a\n'
        entry['screenshot'] = {'file': str(png), 'pixelDimensions': struct.unpack('>II', blob[16:24]),
                               'sha256': hashlib.sha256(blob).hexdigest()}
        if phase in {'active-one-set', 'home-review'}:
            stopped = subprocess.run(['xcrun', 'simctl', 'terminate', DEVICE, 'ch.opengym.native'],
                                     capture_output=True, text=True, timeout=15)
            assert stopped.returncode == 0, 'Could not stop QA App: ' + stopped.stderr
            entry['restartControl'] = 'Official simctl terminate succeeded; XCTest must require .notRunning before relaunch'
        entry['result'] = 'passed'
    except Exception as exc:
        error = str(exc) or type(exc).__name__
        entry.update({'result': 'failed', 'error': error})
    records.append(entry)
    (ROOT / 'observer-results.json').write_text(json.dumps(records, ensure_ascii=False, indent=2) + '\n')
    payload = {'token': token}
    if error is not None: payload['error'] = error
    pending = ready_path.parent / 'continue.pending'
    pending.write_text(json.dumps(payload)); pending.replace(ready_path.parent / 'continue.json')
    print(json.dumps({'phase': phase, 'result': entry['result'], 'error': error}), flush=True)
    return error is None


def main() -> None:
    started = time.monotonic()
    while time.monotonic() - started < 1500:
        path = ROOT / 'run.log'; log = path.read_text(errors='replace') if path.exists() else ''
        for match in re.finditer(r'OPENGYM_FULL_FLOW_READY\s+(/[^\r\n]+/ready\.json)', log):
            ready = Path(match.group(1).strip())
            if str(ready) in seen: continue
            seen.add(str(ready))
            if not capture(ready): raise SystemExit(1)
        if '** TEST EXECUTE SUCCEEDED **' in log or '** TEST SUCCEEDED **' in log:
            completed = {entry['phase'] for entry in records if entry['result'] == 'passed'}
            assert completed == set(phase_order) and len(records) == 8, 'Missing, duplicate or extra checkpoints'
            print('Observer verified all eight checkpoints.', flush=True)
            return
        if '** TEST EXECUTE FAILED **' in log or '** TEST FAILED **' in log:
            raise SystemExit('UI test failed; prior receipts retained.')
        time.sleep(0.2)
    raise SystemExit('Observer timed out; no passing receipt inferred.')


if __name__ == '__main__':
    main()
