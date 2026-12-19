#!/usr/bin/env python3
"""Derive or check the Apple governed-evaluator golden expectations (#70).

The expectations are derived from the pinned canonical evaluation-report vectors
(`evaluation-vectors.json`) without any Swift code, so the Swift adapter tests
compare against an independent reading of the same approved bytes. The canonical
`valid` flag decides admission; nothing here re-validates the frozen schema.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / 'Packages/PlannerCore/Tests/PlannerCoreTests/Fixtures'
VECTORS = FIXTURES / 'evaluation-vectors.json'
GOLDEN = FIXTURES / 'governed-evaluator-golden.json'
OUTCOMES = ('pass', 'fail', 'unknown', 'skipped')
SUMMARY_FIELDS = {'pass': 'passed', 'fail': 'failed', 'unknown': 'unknown', 'skipped': 'skipped'}
REQUESTED_IDENTITY = {
    'build_id': 'build.fixture.1',
    'build_revision': 1,
    'catalog_snapshot_id': 'catalog.fixture.1',
    'ruleset_id': 'rules.fixture.1',
    'ruleset_version': '1.0.0',
    'dependency_graph_id': 'dependencies.core.1',
    'dependency_graph_revision': 1,
}
# Transport outcomes the adapter must keep explicit. None of them may become pass,
# and none may leave an earlier report presented as current.
TRANSPORT_CASES = [
    {'id': 'transport/offline', 'transport': 'offline', 'reason': 'offline'},
    {'id': 'transport/service-unavailable', 'transport': 'service_unavailable', 'reason': 'service_unavailable'},
    {'id': 'transport/other-error', 'transport': 'other_error', 'reason': 'transport_failed'},
    {'id': 'transport/cancelled', 'transport': 'cancelled', 'reason': 'cancelled'},
    {'id': 'transport/non-utf8-bytes', 'transport': 'bytes:ff', 'reason': 'rejected_report'},
    {'id': 'transport/empty-body', 'transport': 'bytes:', 'reason': 'rejected_report'},
]


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f'duplicate JSON member {key!r}')
        result[key] = value
    return result


def tally(findings):
    counts = {}
    for finding in findings:
        outcome, severity = finding['outcome'], finding['severity']
        counts.setdefault(outcome, {}).setdefault(severity, 0)
        counts[outcome][severity] += 1
    return counts


def derive(vectors_bytes: bytes) -> dict:
    bundle = json.loads(vectors_bytes, object_pairs_hook=_unique)
    if bundle.get('schema') != 'evaluation-report.schema.json':
        raise SystemExit('Unexpected vector schema')
    cases = []
    for vector in bundle['cases']:
        case = {'id': vector['id']}
        if not vector['valid']:
            case.update({'verdict': 'unavailable', 'reason': 'rejected_report', 'pass': False})
            cases.append(case)
            continue
        payload = json.loads(vector['payloadJSON'], object_pairs_hook=_unique)
        identity = {key: payload[key] for key in REQUESTED_IDENTITY}
        if identity != REQUESTED_IDENTITY:
            raise SystemExit(f"{vector['id']}: unexpected governed input identity")
        counts = tally(payload['findings'])
        agrees = all(
            payload['summary'][SUMMARY_FIELDS[outcome]] == sum(counts.get(outcome, {}).values())
            for outcome in OUTCOMES
        )
        case.update({
            'verdict': 'reported' if agrees else 'held',
            'result': payload['result'],
            'readiness': payload['deployment_readiness'],
            'summary_agrees': agrees,
            'pass': agrees and payload['result'] == 'valid',
            'first_finding': {
                'outcome': payload['findings'][0]['outcome'],
                'severity': payload['findings'][0]['severity'],
            } if payload['findings'] else None,
            'tally': counts,
        })
        cases.append(case)
    return {
        'schema_version': 'apple-governed-evaluator-golden-1',
        'issue': 'https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/70',
        'vectors': {
            'file': VECTORS.name,
            'sha256': hashlib.sha256(vectors_bytes).hexdigest(),
            'lock': bundle['lock'],
        },
        'requested_identity': REQUESTED_IDENTITY,
        'report_cases': cases,
        'transport_cases': TRANSPORT_CASES,
    }


def render(expectations: dict) -> str:
    return json.dumps(expectations, indent=2, sort_keys=True) + '\n'


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--check', action='store_true', help='fail if the committed file differs')
    group.add_argument('--write', action='store_true', help='rewrite the committed file')
    args = parser.parse_args(argv)
    expected = render(derive(VECTORS.read_bytes()))
    if args.write:
        GOLDEN.write_text(expected)
        return 0
    if not GOLDEN.is_file() or GOLDEN.read_text() != expected:
        print(f'{GOLDEN.relative_to(ROOT)} differs from the derived expectations; rerun with --write and review',
              file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
