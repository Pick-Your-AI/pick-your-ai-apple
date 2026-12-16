"""Apple #77 scenario cost vectors must match the independent Python reference."""
import importlib.util
import json
from pathlib import Path
import sys
import unittest


HERE = Path(__file__).resolve().parents[1]
REPOSITORY = HERE.parents[1]
sys.path.insert(0, str(HERE))
spec = importlib.util.spec_from_file_location("scenario_cost_vectors", HERE / "scenario_cost_vectors.py")
vectors = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vectors)


class ScenarioCostVectorTests(unittest.TestCase):
    def test_committed_fixture_matches_the_reference(self):
        self.assertEqual(vectors.FIXTURE.read_text(), vectors.render())

    def test_canonical_example_reconciles_with_the_frozen_cost_estimate(self):
        record = json.loads((REPOSITORY / 'Packages/PlannerTransfer/Tests/PlannerTransferTests/Fixtures/cost-estimate.json').read_text())
        case = next(case for case in vectors.document()['cases'] if case['name'].startswith('canonical research example'))
        expected = case['expected']
        self.assertEqual(expected['coverage'], record['coverage'])
        self.assertEqual(expected['covered_subtotal'], record['subtotal']['amount'])
        self.assertEqual(expected['unpriced_selection_ids'], record['unpriced_selection_ids'])
        self.assertEqual(len(expected['priced']), len(record['line_items']))
        for priced, line in zip(expected['priced'], record['line_items']):
            for key in ('id', 'selection_id', 'price_rate_id', 'meter', 'quantity', 'assumptions'):
                self.assertEqual(priced[key], line[key], key)
            self.assertEqual(priced['unit_price'], line['unit_price']['amount'])
            self.assertEqual(priced['amount'], line['amount']['amount'])

    def test_uncovered_lines_never_reach_a_total(self):
        for case in vectors.document()['cases']:
            expected = case.get('expected')
            if expected is None:
                continue
            if expected['uncovered'] or case['scenario']['unpriced_selection_ids'] or not expected['priced']:
                self.assertIsNone(expected['total'], case['name'])
                self.assertNotEqual(expected['coverage'], 'complete', case['name'])
                for budget in expected['budgets']:
                    self.assertTrue(budget['assessment'].startswith('unknown:'), case['name'])

    def test_rounding_modes_are_distinguished_by_ties(self):
        amounts = {}
        for case in vectors.document()['cases']:
            if case['name'].startswith('rounding ties at two places'):
                amounts[case['rounding']['mode']] = [line['amount'] for line in case['expected']['priced']]
        self.assertEqual(amounts, {
            'half_even': ['0.12', '0.14', '0.13'], 'half_up': ['0.13', '0.14', '0.13'],
            'up': ['0.13', '0.14', '0.13'], 'down': ['0.12', '0.13', '0.12'],
        })

    def test_rejected_scenarios_name_their_error(self):
        errors = [case['expected_error'] for case in vectors.document()['cases'] if 'expected_error' in case]
        self.assertEqual(sorted(errors), sorted([
            'unit_does_not_match_meter', 'per_day_basis_not_supported', 'quantity_not_representable',
            'duplicate_line_id', 'pricebook_mismatch', 'invalid_rounding_scale',
        ]))


if __name__ == '__main__':
    unittest.main()
