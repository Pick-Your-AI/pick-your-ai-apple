"""The committed #70 golden expectations match an independent derivation."""
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import governed_golden as golden


class GovernedGoldenTests(unittest.TestCase):
    def setUp(self):
        self.vectors = golden.VECTORS.read_bytes()
        self.derived = golden.derive(self.vectors)

    def test_committed_file_matches_derivation(self):
        self.assertEqual(golden.main(['--check']), 0)

    def test_every_canonical_vector_has_one_expectation(self):
        ids = [case['id'] for case in json.loads(self.vectors)['cases']]
        self.assertEqual([case['id'] for case in self.derived['report_cases']], ids)

    def test_all_four_outcomes_and_three_severities_are_covered(self):
        seen = set()
        for case in self.derived['report_cases']:
            for outcome, severities in case.get('tally', {}).items():
                seen.update((outcome, severity) for severity in severities)
        for outcome in golden.OUTCOMES:
            for severity in ('error', 'warning', 'info'):
                self.assertIn((outcome, severity), seen)

    def test_nothing_but_a_consistent_valid_report_is_pass(self):
        for case in self.derived['report_cases']:
            expected = case['verdict'] == 'reported' and case.get('result') == 'valid'
            self.assertEqual(case['pass'], expected, case['id'])
        for case in self.derived['transport_cases']:
            self.assertNotEqual(case['reason'], 'pass')

    def test_summary_disagreement_is_held(self):
        held = [c for c in self.derived['report_cases'] if c['verdict'] == 'held']
        self.assertTrue(held)
        self.assertTrue(all(not c['summary_agrees'] and not c['pass'] for c in held))

    def test_duplicate_members_are_rejected(self):
        with self.assertRaises(ValueError):
            golden.derive(b'{"schema": "evaluation-report.schema.json", "schema": "x", "cases": []}')

    def test_drift_is_detected(self):
        changed = json.loads(self.vectors)
        changed['cases'][0]['payloadJSON'] = changed['cases'][0]['payloadJSON'].replace(
            '"result":"valid"', '"result":"invalid"', 1)
        self.assertNotEqual(golden.derive(json.dumps(changed).encode()), self.derived)


if __name__ == '__main__':
    unittest.main()
