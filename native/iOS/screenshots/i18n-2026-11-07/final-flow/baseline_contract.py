"""Pure validation of all retained prior QA fixtures; never read a device."""
from datetime import datetime
from typing import Any

COMPLETED_NAMES = frozenset({'i18n QA EN 8C17B302', 'i18n QA EN Layout 64E9D205'})
PENDING_NAME = 'i18n QA EN Grid B741CA90'
BASELINE_ROUTINE_NAMES = COMPLETED_NAMES | {PENDING_NAME}
NEW_NAME = 'i18n QA EN Verified C492F6A1'


def index_records(value: Any, label: str) -> dict[str, dict]:
    """Reject malformed records and duplicate IDs before comparing content."""
    assert isinstance(value, list), f'{label} must be an array'
    result: dict[str, dict] = {}
    for record in value:
        assert isinstance(record, dict), f'{label} record must be an object'
        identity = record.get('id')
        assert isinstance(identity, str) and identity, f'{label} ID must be nonempty'
        assert identity not in result, f'Duplicate {label} ID'
        result[identity] = record
    return result


def validate_baseline(state: dict) -> tuple[dict[str, dict], dict[str, dict]]:
    """Require three plans, only two completed; never erase the failed fixture."""
    assert state['format'] == 'opengym-native-v1'
    backup = state['backup']
    assert backup.get('unit', 'kg') == 'kg' and backup.get('lang') == 'en'
    assert backup.get('active') is None, 'Never test over an active workout'
    assert state.get('restDeadline') is None and backup.get('nativeSetTimer') is None
    routines = index_records(backup.get('routines'), 'baseline routines')
    workouts = index_records(backup.get('workouts'), 'baseline workouts')
    assert len(routines) == 3 and len(workouts) == 2, 'Retain all three prior plans and only both completed prior workouts; do not erase or seed unexpected records'
    assert {r.get('name') for r in routines.values()} == BASELINE_ROUTINE_NAMES
    assert {w.get('name') for w in workouts.values()} == COMPLETED_NAMES, 'The pending Grid plan must not have history'
    routines_by_name = {r['name']: r for r in routines.values()}
    for routine in routines.values():
        assert routine.get('prog') == 'off' and len(routine['ex']) == 1
        prescription = routine['ex'][0]
        assert prescription['id'] == '0025' and prescription['mode'] == 'reps'
        assert prescription['sets'] == 3 and prescription['reps'] == 10 and prescription['weight'] == 20
    today = datetime.now().astimezone().strftime('%Y-%m-%d')
    for workout in workouts.values():
        routine = routines_by_name[workout['name']]
        assert workout['d'] == today, 'All QA saved workouts must be today for the exact Home count'
        assert workout.get('routineId') == routine['id'] and workout.get('routineIds') == [routine['id']]
        assert len(workout['entries']) == 1 and workout['entries'][0]['id'] == '0025'
        sets = workout['entries'][0]['sets']
        assert len(sets) == 3 and all(s.get('done') is True and s.get('w') == 20 and s.get('r') == 10 for s in sets)
        assert workout['vol'] == 600 and sum(s['w'] * s['r'] for s in sets) == 600
        assert workout['end'] >= workout['start'] and all(workout['start'] <= s['at'] <= workout['end'] for s in sets)
    return routines, workouts


def protected_records_unchanged(backup: dict, routines: dict[str, dict], workouts: dict[str, dict]) -> tuple[dict[str, dict], dict[str, dict]]:
    """Require all old IDs, complete records and relative order verbatim."""
    current_routines = index_records(backup.get('routines'), 'current routines')
    current_workouts = index_records(backup.get('workouts'), 'current workouts')
    assert [identity for identity in current_routines if identity in routines] == list(routines), 'Protected routine relative order changed'
    assert [identity for identity in current_workouts if identity in workouts] == list(workouts), 'Protected workout relative order changed'
    for identity, original in routines.items():
        assert current_routines.get(identity) == original, 'Protected prior QA routine changed or disappeared'
    for identity, original in workouts.items():
        assert current_workouts.get(identity) == original, 'Protected prior QA workout changed or disappeared'
    return current_routines, current_workouts
