#!/usr/bin/env python3
"""Check that another client checkout imports the same frozen v1 contract as Apple.

Partial preparation for Pick-Your-AI/pick-your-ai-apple#108. It compares
contract identity, policy baselines and version locks only. It does not run the
other client's code, so it cannot show runtime agreement. The coverage record in
the output keeps every unexecuted #108 check marked as unverified.
"""
import argparse
import json
from pathlib import Path
import subprocess
import sys

import run as reference


HERE = Path(__file__).resolve().parent
CROSS_CLIENT_LOCK = json.loads((HERE / 'cross-client-lock.json').read_text())
CONTRACT_PATH = Path('contracts/v1')

# One row per #108 criterion part. A status is 'checked-here' only when this
# tool or an existing Apple suite executes it; everything else stays unverified.
COVERAGE = (
    {
        'criterion': 'Android imports the same contract identity, policy baselines and version lock as Apple',
        'status': 'checked-here',
        'evidence': 'client_locks.py: Android contracts/v1 manifest bytes and every listed file hash',
    },
    {
        'criterion': 'Apple, Python reference and web consumers agree on the pinned wire corpus',
        'status': 'existing-apple-suite',
        'evidence': 'cross_client.py --check and PlannerConformance CrossClientTests (cross-client-lock.json)',
    },
    {
        'criterion': 'Android runtime replays the same pinned wire corpus',
        'status': 'unverified',
        'evidence': 'No Android consumer harness runs here; the Android client is unshipped',
    },
    {
        'criterion': 'Builds, shares, revisions and decimal prices round-trip through the shared service',
        'status': 'unverified',
        'evidence': 'The canonical service (#44) and share lifecycle (#48) are not available',
    },
    {
        'criterion': 'Older client versions work against service migrations',
        'status': 'unverified',
        'evidence': 'No service migrations exist yet; Apple local store migrations are a separate fixture',
    },
)


def git_revision(root):
    """Return the exact checked-out commit, or refuse an unidentified tree."""
    try:
        top = subprocess.run(
            ['git', '-C', str(root), 'rev-parse', '--show-toplevel'],
            capture_output=True, text=True, check=True, timeout=30)
        completed = subprocess.run(
            ['git', '-C', str(root), 'rev-parse', '--verify', 'HEAD^{commit}'],
            capture_output=True, text=True, check=True, timeout=30)
        # Untracked files count too: an extra file in the import is not the frozen contract.
        status = subprocess.run(
            ['git', '-C', str(root), 'status', '--porcelain', '--untracked-files=all', '--', str(CONTRACT_PATH)],
            capture_output=True, text=True, check=True, timeout=30)
    except (OSError, subprocess.SubprocessError) as error:
        raise ValueError(f'Client checkout must be a git work tree: {root}') from error
    # A directory inside another repository would report that repository's commit.
    if Path(top.stdout.strip()).resolve() != Path(root).resolve():
        raise ValueError(f'Client checkout must be the root of its own git work tree: {root}')
    if status.stdout.strip():
        raise ValueError('Client contract import has uncommitted changes')
    return completed.stdout.strip()


def check_committed_paths(root, revision, manifest):
    """A clean git status can hide ignored local copies of required files."""
    names = ['IMPORT_MANIFEST.json', *(entry['path'] for entry in manifest['files'])]
    required = [(CONTRACT_PATH / name).as_posix() for name in names]
    try:
        tree = subprocess.run(
            ['git', '-C', str(root), 'ls-tree', '-r', '--name-only', '-z', revision, '--', *required],
            capture_output=True, text=True, check=True, timeout=30)
    except (OSError, subprocess.SubprocessError) as error:
        raise ValueError('Cannot inspect the client contract in the reported commit') from error
    missing = set(required).difference(tree.stdout.split('\0'))
    if missing:
        raise ValueError(f'Client commit is missing a required contract file: {min(missing)}')


def check_client(root, client):
    """Verify one client's frozen import against Apple's trusted lock."""
    root = Path(root)
    # resolve() would follow a symlinked root on both sides of the work tree check.
    if root.is_symlink():
        raise ValueError(f'Client checkout must not be a symlink: {root}')
    if not root.is_dir():
        raise ValueError(f'Client checkout is not a directory: {root}')
    contract_root = root / CONTRACT_PATH
    if contract_root.is_symlink() or not contract_root.is_dir():
        raise ValueError(f'Client contract import must be a real directory: {contract_root}')
    revision = git_revision(root)
    if CROSS_CLIENT_LOCK['contractVersion'] != reference.LOCK['contract_version']:
        raise ValueError('Apple cross-client and contract locks disagree on the contract version')
    manifest = reference.verify_source(contract_root)
    check_committed_paths(root, revision, manifest)
    return {
        'client': client,
        'revision': revision,
        'contractVersion': manifest['contract_version'],
        'importManifestSHA256': reference.LOCK['import_manifest_sha256'],
        'referenceRevision': reference.LOCK['source_revision'],
        'files': len(manifest['files']),
    }


def report(android_root):
    return {
        'scope': 'Pick-Your-AI/pick-your-ai-apple#108 (partial): contract lock agreement only',
        'clients': [check_client(android_root, 'android')],
        'coverage': [dict(row) for row in COVERAGE],
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--android-root', type=Path, required=True,
                        help='Read-only checkout of Pick-Your-AI/pick-your-ai-android')
    arguments = parser.parse_args(argv)
    try:
        result = report(arguments.android_root)
    except (ValueError, OSError, KeyError, json.JSONDecodeError) as error:
        print(f'Client contract lock check failed: {error}', file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == '__main__':
    sys.exit(main())
