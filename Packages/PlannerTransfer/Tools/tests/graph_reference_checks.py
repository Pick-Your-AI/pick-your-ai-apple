"""Preserve Graph validation when composing the seven-corpus reference gate.

All inputs are disposable copies of the unchanged frozen schema and fixtures.
The inherited observation helper calls the real installed reference validator.
"""

import json
import os
import stat
import unittest

import reference_helper_checks as helpers


class GraphReferenceChecks(unittest.TestCase):
    run_copy = helpers.ReferenceHelperChecks.run_copy
    require_failure = helpers.ReferenceHelperChecks.require_failure

    def test_graph_generator_invariants_reject_in_all_python_modes(self):
        cases = (
            ('dependent_kind', 'count', 'Expected exactly 29 dependency graph kinds'),
            ('depends_on_kind', 'count', 'Expected exactly 29 dependency graph kinds'),
            ('relationship', 'count', 'Expected four dependency graph relationships and eight activations'),
            ('activation', 'count', 'Expected four dependency graph relationships and eight activations'),
            ('relationship', 'duplicate', 'Duplicate dependency graph vector names'),
        )
        for field, change, diagnostic in cases:
            def mutate(root):
                path = root / 'Sources/PlannerTransfer/Resources/dependency-graph.schema.json'
                schema = json.loads(path.read_text())
                values = schema['properties']['edges']['items']['properties'][field]['enum']
                if change == 'count':
                    values.pop()
                else:
                    values[1] = values[0]
                path.write_text(json.dumps(schema))

            for mode in helpers.MODES:
                with self.subTest(field=field, change=change, mode=mode):
                    result, trace = self.run_copy(mode, mutate, script='dependency_graph_vectors.py')
                    self.require_failure(result, diagnostic)
                    self.assertNotIn('deterministic generation verified', result.stdout)
                    self.assertEqual(trace['validator_calls'], 0)

    def test_missing_graph_inputs_never_emit_success_receipts(self):
        for relative in (
            'Sources/PlannerTransfer/Resources/dependency-graph.schema.json',
            'Tests/PlannerTransferTests/Fixtures/dependency-graph.json',
            'Tests/PlannerTransferTests/Fixtures/dependency-graph-conformance.json',
        ):
            def remove(root):
                (root / relative).unlink()

            for mode in helpers.MODES:
                with self.subTest(input=relative, mode=mode):
                    result, _ = self.run_copy(mode, remove)
                    self.require_failure(result, 'FileNotFoundError')

    def test_graph_write_rejects_inadmissible_outputs_without_changing_them(self):
        marker = b'synthetic linked marker\n'
        for kind in ('symlink', 'fifo', 'directory'):
            for mode in helpers.MODES:
                with self.subTest(kind=kind, mode=mode):
                    seen = {}

                    def replace_output(root):
                        output = root / OUTPUT
                        output.unlink()
                        if kind == 'symlink':
                            (root / 'marker').write_bytes(marker)
                            output.symlink_to(root / 'marker')
                        elif kind == 'fifo':
                            os.mkfifo(output, 0o600)
                        else:
                            output.mkdir()
                        seen['entries'] = sorted(p.name for p in output.parent.iterdir())

                    def inspect(root):
                        output = root / OUTPUT
                        seen['after'] = sorted(p.name for p in output.parent.iterdir())
                        info = output.lstat()
                        seen['kind'] = ('symlink' if stat.S_ISLNK(info.st_mode) else
                                        'fifo' if stat.S_ISFIFO(info.st_mode) else
                                        'directory' if stat.S_ISDIR(info.st_mode) else 'other')
                        if kind == 'symlink':
                            seen['marker'] = (root / 'marker').read_bytes()
                        if kind == 'directory':
                            seen['children'] = list(output.iterdir())

                    result, _ = self.run_copy(mode, replace_output, inspect, script='dependency_graph_vectors.py',
                                              arguments=['--write'])
                    self.require_failure(result, 'Graph vectors output must be a regular file')
                    self.assertNotIn('deterministic generation verified', result.stdout)
                    self.assertEqual(seen['after'], seen['entries'])
                    self.assertEqual(seen['kind'], kind)
                    if kind == 'symlink':
                        self.assertEqual(seen['marker'], marker)
                    if kind == 'directory':
                        self.assertEqual(seen['children'], [])

    def test_graph_inputs_reject_nonregular_oversized_and_malformed_files(self):
        def as_fifo(path):
            path.unlink()
            os.mkfifo(path, 0o600)

        def as_symlink(path):
            target = path.with_name(path.name + '.target')
            path.rename(target)
            path.symlink_to(target)

        def oversized(path):
            path.write_bytes(path.read_bytes() + b' ' * (2 * 1024 * 1024))

        def malformed(path):
            path.write_bytes(path.read_bytes()[:-2])

        changes = (
            (as_fifo, 'Graph input must be a regular file'),
            (as_symlink, 'OSError'),
            (oversized, 'Graph input must be a regular file of at most 2097152 bytes'),
            (malformed, 'JSONDecodeError'),
        )
        for relative in (SCHEMA, FIXTURE, OUTPUT):
            for change, diagnostic in changes:
                if relative == OUTPUT and change is malformed:
                    diagnostic = 'Graph vectors are stale'
                for mode in helpers.MODES:
                    with self.subTest(input=relative, change=change.__name__, mode=mode):
                        result, _ = self.run_copy(mode, lambda root: change(root / relative),
                                                  script='dependency_graph_vectors.py')
                        self.require_failure(result, diagnostic)
                        self.assertNotIn('deterministic generation verified', result.stdout)

    def test_graph_write_recovers_a_stale_regular_output_and_keeps_its_mode(self):
        for mode in helpers.MODES:
            with self.subTest(mode=mode):
                seen = {}

                def stale(root):
                    output = root / OUTPUT
                    seen['expected'] = output.read_bytes()
                    output.write_bytes(b'[]\n')
                    output.chmod(0o640)

                def inspect(root):
                    output = root / OUTPUT
                    seen['bytes'] = output.read_bytes()
                    seen['mode'] = stat.S_IMODE(output.stat().st_mode)
                    seen['entries'] = sorted(p.name for p in output.parent.iterdir()
                                             if p.name.startswith('.dependency-graph-'))

                result, _ = self.run_copy(mode, stale, inspect, script='dependency_graph_vectors.py',
                                          arguments=['--write'])
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('deterministic generation verified', result.stdout)
                self.assertEqual(seen['bytes'], seen['expected'])
                self.assertEqual(seen['mode'], 0o640)
                self.assertEqual(seen['entries'], [])


SCHEMA = 'Sources/PlannerTransfer/Resources/dependency-graph.schema.json'
FIXTURE = 'Tests/PlannerTransferTests/Fixtures/dependency-graph.json'
OUTPUT = 'Tests/PlannerTransferTests/Fixtures/dependency-graph-conformance.json'
