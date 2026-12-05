"""Prepare only the English i18n QA test run; never launch tests or devices."""
import argparse
import hashlib
import json
import plistlib
from pathlib import Path
from typing import Any
from baseline_contract import validate_baseline

ROOT = Path('/tmp/opengym-i18n-20261106/full-flow-en-verified')


def expand_testroot(value: Any, source_root: Path) -> Any:
    if isinstance(value, dict): return {key: expand_testroot(child, source_root) for key, child in value.items()}
    if isinstance(value, list): return [expand_testroot(child, source_root) for child in value]
    if isinstance(value, str): return value.replace('__TESTROOT__', str(source_root))
    return value


def configure_targets(value: Any, environment: dict[str, str]) -> int:
    changed = 0
    if isinstance(value, dict):
        if str(value.get('TestBundlePath', '')).endswith('/OpenGymNativeUITests.xctest'):
            value.setdefault('EnvironmentVariables', {}).update(environment); changed += 1
        for child in value.values(): changed += configure_targets(child, environment)
    elif isinstance(value, list):
        for child in value: changed += configure_targets(child, environment)
    return changed


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='The xctestrun from root-final build-for-testing')
    source = parser.parse_args().source.resolve(strict=True)
    destination = ROOT / 'full-flow.xctestrun'
    if destination.exists(): raise SystemExit('Preserve the configured run; use a fresh directory/name for retries.')
    config = json.loads((ROOT / 'full-flow-config.json').read_text())
    if config['device'] != 'E8F02659-5D5C-4193-8864-71AF6612DA71': raise SystemExit('Independent i18n QA Duo only.')
    if config['routineName'] != 'i18n QA EN Verified C492F6A1': raise SystemExit('Unexpected QA routine name.')
    if config.get('selectorCompatibilityVerified') is not True: raise SystemExit('Root must resolve and verify the English UI selectors first.')
    if not isinstance(config['baselineSHA256'], str) or len(config['baselineSHA256']) != 64: raise SystemExit('Root must freeze the actual QA baseline SHA.')
    metadata = json.loads((ROOT / 'baseline.json').read_text())
    if metadata[config['device']]['sha256'] != config['baselineSHA256']: raise SystemExit('Baseline metadata/config hashes disagree.')
    raw = (ROOT / config['baselineFile']).read_bytes()
    if hashlib.sha256(raw).hexdigest() != config['baselineSHA256']: raise SystemExit('Baseline bytes changed.')
    baseline_state = json.loads(raw)
    validate_baseline(baseline_state)
    payload = expand_testroot(plistlib.loads(source.read_bytes()), source.parent)
    count = configure_targets(payload, config['environment'])
    if count != 1: raise SystemExit(f'Expected one UI-test target, found {count}; nothing written.')
    destination.write_bytes(plistlib.dumps(payload, sort_keys=False))
    receipt = {'source': str(source), 'sourceSHA256': hashlib.sha256(source.read_bytes()).hexdigest(),
               'configured': str(destination), 'configuredSHA256': hashlib.sha256(destination.read_bytes()).hexdigest(),
               'device': config['device'], 'routineName': config['routineName'], 'environment': config['environment'],
               'selector': config['selector'], 'baselineSHA256': config['baselineSHA256'],
               'note': 'Preparation only. No test or device operation has run.'}
    (ROOT / 'prepared-run.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps(receipt, indent=2))


if __name__ == '__main__':
    main()
