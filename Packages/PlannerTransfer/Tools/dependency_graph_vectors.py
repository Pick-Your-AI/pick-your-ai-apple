"""Generate only synthetic mutations of the unchanged frozen dependency graph.

The canonical graph is a structural fixture, not approved executable policy.
Python and Swift consume the same compact mutations and record client subsets.
"""
import argparse
from copy import deepcopy
import json
import os
from pathlib import Path
import stat
import tempfile
from contract_checks import require

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / 'Sources/PlannerTransfer/Resources'
FIXTURES = ROOT / 'Tests/PlannerTransferTests/Fixtures'
OUTPUT = FIXTURES / 'dependency-graph-conformance.json'
INPUT_LIMIT = 2 * 1024 * 1024


def read_regular(path, limit=INPUT_LIMIT):
    """Read bounded text from an opened regular file; never wait on a FIFO or follow a link."""
    flags = os.O_RDONLY | getattr(os, 'O_NONBLOCK', 0) | getattr(os, 'O_NOFOLLOW', 0)
    descriptor = os.open(path, flags)
    try:
        info = os.fstat(descriptor)
        if not stat.S_ISREG(info.st_mode) or info.st_size > limit:
            raise ValueError(f'Graph input must be a regular file of at most {limit} bytes: {path.name}')
        with os.fdopen(descriptor, 'rb', closefd=False) as stream:
            data = stream.read(limit + 1)
        if len(data) > limit:
            raise ValueError(f'Graph input must be a regular file of at most {limit} bytes: {path.name}')
        return data.decode('utf-8')
    finally:
        os.close(descriptor)


def write_output(path, text):
    """Stage complete bytes, then replace only a regular or missing output entry."""
    def admitted():
        try:
            info = path.lstat()
        except FileNotFoundError:
            return None
        if not stat.S_ISREG(info.st_mode):
            raise ValueError(f'Graph vectors output must be a regular file: {path.name}')
        return info

    before = admitted()
    data = text.encode('utf-8')
    descriptor, staged = tempfile.mkstemp(prefix='.dependency-graph-', suffix='.tmp', dir=path.parent)
    try:
        with os.fdopen(descriptor, 'wb') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if before is not None:
            os.chmod(staged, stat.S_IMODE(before.st_mode))
        after = admitted()
        if (before is None) != (after is None) or (
                before is not None and (before.st_dev, before.st_ino) != (after.st_dev, after.st_ino)):
            raise ValueError(f'Graph vectors output changed during regeneration: {path.name}')
        os.replace(staged, path)
    finally:
        if os.path.lexists(staged):
            os.unlink(staged)


def vectors():
    schema = json.loads(read_regular(RESOURCES / 'dependency-graph.schema.json'))
    fixture = json.loads(read_regular(FIXTURES / 'dependency-graph.json'))
    edge_schema = schema['properties']['edges']['items']
    first = fixture['edges'][0]
    cases = []

    def add(name, path=(), value=None, *, operation='set', valid=False, canonical=None):
        case = dict(name='dependency-graph:' + name, path=list(path), operation=operation,
                    canonicalValid=valid if canonical is None else canonical, clientValid=valid)
        if operation == 'set':
            case['json'] = json.dumps(value, ensure_ascii=False, separators=(',', ':'))
        cases.append(case)

    add('canonical-fixture', operation='none', valid=True)
    for key in schema['required']:
        add('missing-' + key, [key], operation='remove')
        add('null-' + key, [key], None)
        add('wrong-type-' + key, [key], True)
    for key in edge_schema['required']:
        path = ['edges', '0', key]
        add('edge-missing-' + key, path, operation='remove')
        add('edge-null-' + key, path, None)
        add('edge-wrong-type-' + key, path, True)
    for key in ('dependent_kind', 'depends_on_kind'):
        kinds = edge_schema['properties'][key]['enum']
        require(len(kinds) == 29, 'Expected exactly 29 dependency graph kinds')
        for kind in kinds:
            add(key + '-' + kind, ['edges', '0', key], kind, valid=True)
        add('unknown-' + key, ['edges', '0', key], 'future_unsupported')
    relationships = edge_schema['properties']['relationship']['enum']
    activations = edge_schema['properties']['activation']['enum']
    require(len(relationships) == 4 and len(activations) == 8,
            'Expected four dependency graph relationships and eight activations')
    for relationship in relationships:
        for activation in activations:
            edge = dict(first, relationship=relationship, activation=activation)
            add(relationship + '-' + activation, ['edges', '0'], edge, valid=True)
    for key in ('relationship', 'activation'):
        add('unknown-' + key, ['edges', '0', key], 'future_unsupported')
    add('unsupported-version', ['schema_version'], '2.0.0')
    add('wrong-root', [], [])
    add('invalid-id', ['id'], 'INVALID ID')
    add('invalid-edge-id', ['edges', '0', 'id'], 'INVALID ID')
    add('zero-revision', ['revision'], 0)
    add('negative-revision', ['revision'], -1)
    add('fractional-revision', ['revision'], 1.5)
    add('empty-edges', ['edges'], [])
    add('nonobject-edge', ['edges', '0'], [])
    add('empty-rationale', ['edges', '0', 'rationale'], '')
    add('unicode-rationale', ['edges', '0', 'rationale'], '\U0001f642', valid=True)
    add('unknown-root-field', ['future_field'], True)
    add('unknown-edge-field', ['edges', '0', 'future_field'], True)
    # Frozen v1 does not encode per-selection placement, roles or memory pools.
    for key in ('placement', 'component_role', 'memory_pool'):
        add('unsupported-' + key, ['edges', '0', key], 'synthetic')
    add('unsupported-hybrid-activation', ['edges', '0', 'activation'], 'hybrid')
    add('unsupported-extensions', ['extensions'], {'x_fixture': True})
    # The schema leaves repeated IDs, self edges and cycles to receiving policy.
    add('repeated-edge-preserved', ['edges'], [first, fixture['edges'][1], first], valid=True)
    add('self-edge-preserved', ['edges', '0', 'depends_on_kind'], first['dependent_kind'], valid=True)
    reverse = dict(first, id='dep.synthetic.reverse', dependent_kind=first['depends_on_kind'],
                   depends_on_kind=first['dependent_kind'])
    add('cycle-preserved', ['edges'], [first, reverse], valid=True)
    invalid = deepcopy(first)
    del invalid['rationale']
    add('one-invalid-edge-rejects-whole-graph', ['edges'], [first, invalid])
    # Deliberate representation subsets; not canonical-schema failures.
    add('unsupported-large-revision', ['revision'], 9_007_199_254_740_993, canonical=True)
    add('unsupported-terminal-newline-id', ['id'], 'graph.valid\n', canonical=True)
    add('unsupported-terminal-newline-edge-id', ['edges', '0', 'id'], 'edge.valid\n', canonical=True)
    require(len({case['name'] for case in cases}) == len(cases),
            'Duplicate dependency graph vector names')
    return cases


def encoded_vectors():
    return '[\n' + ',\n'.join(json.dumps(case, ensure_ascii=False, separators=(',', ':'))
                            for case in vectors()) + '\n]\n'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', action='store_true', help='regenerate only the synthetic mutation file')
    args = parser.parse_args()
    expected = encoded_vectors()
    if args.write:
        write_output(OUTPUT, expected)
    else:
        if read_regular(OUTPUT) != expected:
            raise SystemExit('Graph vectors are stale; run dependency_graph_vectors.py --write')
    print(f'Dependency graph vectors: {len(vectors())}; deterministic generation verified.')
