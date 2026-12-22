"""Another client's frozen contract import must match Apple's lock (Pick-Your-AI/pick-your-ai-apple#108)."""
import contextlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import client_locks  # noqa: E402


def git(root, *arguments):
    subprocess.run(
        ['git', '-C', str(root), '-c', 'user.name=fixture', '-c', 'user.email=fixture@example.invalid',
         '-c', 'commit.gpgsign=false', *arguments],
        check=True, capture_output=True, timeout=30)


class ClientLockTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.contract = Path(os.environ['CONTRACT_ROOT']).resolve()
        cls.manifest = json.loads((cls.contract / 'IMPORT_MANIFEST.json').read_text())

    def make_client(self, *, commit=True, ignored=None):
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root, True)
        target = root / 'contracts/v1'
        target.mkdir(parents=True)
        shutil.copyfile(self.contract / 'IMPORT_MANIFEST.json', target / 'IMPORT_MANIFEST.json')
        for entry in self.manifest['files']:
            destination = target / entry['path']
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(self.contract / entry['path'], destination)
        if commit:
            if ignored:
                (root / '.gitignore').write_text(f'/contracts/v1/{ignored}\n')
            git(root, 'init', '-q')
            git(root, 'add', '-A')
            git(root, 'commit', '-q', '-m', 'fixture')
        return root

    def run_main(self, root):
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = client_locks.main(['--android-root', str(root)])
        return code, stdout.getvalue(), stderr.getvalue()

    def first_file(self, root):
        return root / 'contracts/v1' / self.manifest['files'][0]['path']

    def test_matching_import_reports_the_exact_revision_and_keeps_unrun_checks_unverified(self):
        root = self.make_client()
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stderr), (0, ''))
        result = json.loads(stdout)
        head = subprocess.run(['git', '-C', str(root), 'rev-parse', 'HEAD'],
                              capture_output=True, text=True, check=True).stdout.strip()
        [client] = result['clients']
        self.assertEqual(client['client'], 'android')
        self.assertEqual(client['revision'], head)
        self.assertEqual(client['contractVersion'], '1.0.0')
        self.assertEqual(client['files'], len(self.manifest['files']))
        statuses = [row['status'] for row in result['coverage']]
        self.assertEqual(statuses.count('checked-here'), 1)
        self.assertGreaterEqual(statuses.count('unverified'), 3)

    def test_one_changed_policy_byte_fails_without_a_report(self):
        root = self.make_client()
        path = root / 'contracts/v1/baseline/core-ruleset.json'
        path.write_bytes(path.read_bytes() + b' ')
        git(root, 'commit', '-q', '-am', 'drift')
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('Frozen import hash mismatch: baseline/core-ruleset.json', stderr)

    def test_a_different_version_lock_fails_on_the_manifest_hash(self):
        root = self.make_client()
        path = root / 'contracts/v1/IMPORT_MANIFEST.json'
        path.write_text(path.read_text().replace('"1.0.0"', '"1.0.1"', 1))
        git(root, 'commit', '-q', '-am', 'version drift')
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('Frozen import manifest differs from contract-lock.json', stderr)

    def test_a_missing_listed_file_fails(self):
        root = self.make_client()
        git(root, 'rm', '-q', str(self.first_file(root).relative_to(root)))
        git(root, 'commit', '-q', '-m', 'remove')
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('Client contract lock check failed', stderr)

    def test_uncommitted_changes_to_the_import_are_refused_even_when_hashes_match(self):
        root = self.make_client()
        path = self.first_file(root)
        path.chmod(path.stat().st_mode | 0o100)
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('uncommitted changes', stderr)

    def test_an_untracked_file_in_the_import_is_refused(self):
        root = self.make_client()
        (root / 'contracts/v1/extra.json').write_text('{}')
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('uncommitted changes', stderr)

    def test_an_ignored_local_copy_cannot_supply_a_file_missing_from_the_commit(self):
        for name in ('IMPORT_MANIFEST.json', 'baseline/core-ruleset.json'):
            with self.subTest(name=name):
                root = self.make_client(ignored=name)
                git(root, 'check-ignore', '-q', f'contracts/v1/{name}')
                code, stdout, stderr = self.run_main(root)
                self.assertEqual((code, stdout), (1, ''))
                self.assertIn(f'contracts/v1/{name}', stderr)

    def test_a_directory_inside_another_repository_is_refused(self):
        outer = self.make_client()
        inner = outer / 'nested'
        shutil.copytree(outer / 'contracts', inner / 'contracts')
        git(outer, 'add', '-A')
        git(outer, 'commit', '-q', '-m', 'nested copy')
        code, stdout, stderr = self.run_main(inner)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('root of its own git work tree', stderr)

    def test_a_tree_without_git_identity_is_refused(self):
        root = self.make_client(commit=False)
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('must be a git work tree', stderr)

    def test_a_symlinked_contract_directory_is_refused(self):
        source = self.make_client()
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root, True)
        (root / 'contracts').mkdir()
        (root / 'contracts/v1').symlink_to(source / 'contracts/v1', target_is_directory=True)
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('must be a real directory', stderr)

    def test_a_symlinked_client_root_is_refused(self):
        source = self.make_client()
        links = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, links, True)
        root = links / 'android'
        root.symlink_to(source, target_is_directory=True)
        code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('must not be a symlink', stderr)

    def test_a_fifo_in_place_of_a_listed_file_fails_without_waiting(self):
        root = self.make_client()
        path = self.first_file(root)
        path.unlink()
        os.mkfifo(path)
        # git reports the type change first; bypass it to reach the byte check.
        with mock.patch.object(client_locks, 'git_revision', return_value='0' * 40):
            code, stdout, stderr = self.run_main(root)
        self.assertEqual((code, stdout), (1, ''))
        self.assertIn('must be a regular file', stderr)


if __name__ == '__main__':
    unittest.main()
