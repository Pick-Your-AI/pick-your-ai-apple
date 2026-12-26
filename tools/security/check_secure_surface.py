#!/usr/bin/env python3
"""Reject unreviewed log, clipboard, plain-HTTP, Keychain and transport-security paths.

Pick-Your-AI/pick-your-ai-apple#99. App and package code must not write diagnostics or
copied text, weaken App Transport Security, add a plain-HTTP literal, lower file
protection, or call the Keychain outside the one reviewed store. A new path of that kind
needs a reviewed entry in ALLOWED below, so a reviewer sees it in the diff.

Findings name the file, line and rule only, never the matched text, so a finding cannot
copy a secret into a CI log. This is a source check, not proof of runtime behavior.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
SCANNED = ('App', 'Packages')
SKIPPED_PARTS = {'Tests', '.build', '.swiftpm', 'DerivedData'}
KEYCHAIN_STORE = 'Packages/PlannerData/Sources/PlannerData/SessionCredentialStore.swift'

SWIFT_RULES = [
    ('clipboard', re.compile(r'\b(?:UIPasteboard|NSPasteboard)\b')),
    ('diagnostic-log', re.compile(r'(?<![\w.])(?:print|debugPrint|dump|NSLog|os_log)\s*\(|\bLogger\s*\(|\bOSLog\s*\(')),
    ('plain-http', re.compile(r'\bhttp://')),
    ('weak-keychain-class', re.compile(
        r'\bkSecAttrAccessible(?:Always|AlwaysThisDeviceOnly|AfterFirstUnlock|WhenUnlocked)\b(?!ThisDeviceOnly)')),
    # Any key spelling (cast or not, dictionary literal or subscript assignment) set to true or kCFBooleanTrue.
    ('keychain-sync', re.compile(
        r'\bkSecAttrSynchronizableAny\b'
        r'|\bkSecAttrSynchronizable\b(?:\s+as\s+(?:String|NSString|CFString))?\s*\]?\s*[:=]\s*(?:true|kCFBooleanTrue)\b')),
    ('no-file-protection', re.compile(r'(?:FileProtectionType\.none|\.noFileProtection)\b')),
    ('keychain-call', re.compile(r'\bSecItem(?:Add|Update|CopyMatching|Delete)\s*\(')),
]
# Keys that weaken App Transport Security, in a plist, build setting or Swift source.
ATS_RULE = ('transport-exception', re.compile(
    r'NSAllowsArbitraryLoads|NSAllowsLocalNetworking|NSExceptionAllowsInsecureHTTPLoads'
    r'|NSTemporaryExceptionAllowsInsecureHTTPLoads|NSExceptionMinimumTLSVersion'
    r'|NSTemporaryExceptionMinimumTLSVersion|NSExceptionRequiresForwardSecrecy'
    r'|NSTemporaryExceptionRequiresForwardSecrecy|INFOPLIST_KEY_NSAppTransportSecurity'))
CONFIG_SUFFIXES = {'.plist', '.pbxproj', '.xcconfig', '.entitlements', '.swift'}

# Reviewed exceptions: (path, rule) -> reason. Every entry must still match something.
ALLOWED = {
    ('Packages/PlannerData/Sources/DraftCrashProbe/DraftCrashProbe.swift', 'diagnostic-log'):
        'Crash-replay test executable; prints a fixed status line with no draft content.',
    ('Packages/PlannerData/Sources/PendingWriteCrashProbe/PendingWriteCrashProbe.swift', 'diagnostic-log'):
        'Crash-replay test executable; prints a fixed mode name with no build content.',
    (KEYCHAIN_STORE, 'keychain-call'):
        'The one reviewed Keychain store (#99).',
}


def scanned_files(root):
    for top in SCANNED:
        base = root / top
        if not base.is_dir():
            continue
        for path in sorted(base.rglob('*')):
            relative = path.relative_to(root)
            if SKIPPED_PARTS & set(relative.parts) or not path.is_file() or path.is_symlink():
                continue
            if path.suffix in CONFIG_SUFFIXES:
                yield relative.as_posix(), path


def findings(root=ROOT):
    found, used = [], set()
    for name, path in scanned_files(root):
        text = path.read_text(encoding='utf-8', errors='replace')
        rules = ([ATS_RULE] + (SWIFT_RULES if path.suffix == '.swift' else []))
        for number, line in enumerate(text.splitlines(), 1):
            for rule, pattern in rules:
                if not pattern.search(line):
                    continue
                if (name, rule) in ALLOWED:
                    used.add((name, rule))
                else:
                    found.append(f'{name}:{number}: {rule}')
    for name, rule in sorted(set(ALLOWED) - used):
        found.append(f'{name}: stale allowance for {rule}')
    return found


def main(argv=None):
    root = Path(argv[0]) if argv else ROOT
    result = findings(root)
    for line in result:
        print(line)
    print(f'{len(result)} secure-surface finding(s)')
    return 1 if result else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
