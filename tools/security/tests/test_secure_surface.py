"""Pick-Your-AI/pick-your-ai-apple#99: the secure-surface source check and its rejected cases."""
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_secure_surface as surface

STORE = surface.KEYCHAIN_STORE
PROBES = [name for name, rule in surface.ALLOWED if rule == 'diagnostic-log']


class SecureSurfaceTests(unittest.TestCase):
    def tree(self, files):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        baseline = {STORE: 'let s = SecItemAdd(q, nil)\n'}
        baseline.update({probe: 'print("verified")\n' for probe in PROBES})
        baseline.update(files)
        for name, text in baseline.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding='utf-8')
        return root

    def test_the_current_repository_has_no_unreviewed_finding(self):
        self.assertEqual(surface.findings(), [])

    def test_each_rejected_path_is_reported_by_rule_without_its_text(self):
        cases = {
            'clipboard': 'UIPasteboard.general.string = token',
            'diagnostic-log': 'NSLog("%@", token)',
            'plain-http': 'let url = URL(string: "http://example.invalid")',
            'weak-keychain-class': 'q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock',
            'keychain-sync': 'q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny',
            'no-file-protection': 'try fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: p)',
            'keychain-call': 'SecItemDelete(query as CFDictionary)',
            'transport-exception': 'let key = "NSAllowsArbitraryLoads"',
        }
        for rule, line in cases.items():
            with self.subTest(rule=rule):
                root = self.tree({'App/Leak.swift': 'let token = "synthetic-secret-91"\n' + line + '\n'})
                result = surface.findings(root)
                self.assertEqual(result, [f'App/Leak.swift:2: {rule}'])
                self.assertNotIn('synthetic-secret-91', '\n'.join(result))

    def test_every_spelling_of_a_synchronized_keychain_item_is_reported(self):
        lines = [
            'let q = [kSecAttrSynchronizable as String: true]',
            'query[kSecAttrSynchronizable as String] = true',
            'query[kSecAttrSynchronizable as String] = kCFBooleanTrue',
            'let q: [CFString: Any] = [kSecAttrSynchronizable: kCFBooleanTrue!]',
            'q[kSecAttrSynchronizable] = true',
            'let q = [kSecAttrSynchronizable as NSString: true]',
            'q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny',
        ]
        for line in lines:
            with self.subTest(line=line):
                root = self.tree({'App/Sync.swift': line + '\n'})
                self.assertEqual(surface.findings(root), ['App/Sync.swift:1: keychain-sync'])

    def test_a_keychain_item_kept_off_sync_passes(self):
        root = self.tree({'App/NoSync.swift': 'let q = [kSecAttrSynchronizable as String: false]\n'
                                              'query[kSecAttrSynchronizable as String] = kCFBooleanFalse\n'
                                              'if query[kSecAttrSynchronizable as String] == true { }\n'})
        self.assertEqual(surface.findings(root), [])

    def test_transport_exceptions_are_found_in_plists_and_build_settings(self):
        root = self.tree({
            'App/Info.plist': '<key>NSAllowsArbitraryLoads</key><true/>\n',
            'App/Planner.xcodeproj/project.pbxproj': 'INFOPLIST_KEY_NSAppTransportSecurity = x;\n',
            'Packages/X/Config.xcconfig': 'A = NSExceptionMinimumTLSVersion\n',
        })
        self.assertEqual(surface.findings(root), [
            'App/Info.plist:1: transport-exception',
            'App/Planner.xcodeproj/project.pbxproj:1: transport-exception',
            'Packages/X/Config.xcconfig:1: transport-exception',
        ])

    def test_reviewed_uses_tests_and_similar_names_pass(self):
        root = self.tree({
            'Packages/P/Sources/P/Blueprint.swift': 'let b = blueprint(x); value.print(y)\n'
                                                    'let c = kSecAttrAccessibleWhenUnlockedThisDeviceOnly\n'
                                                    'let u = URL(string: "https://example.invalid")\n',
            'Packages/P/Tests/PTests/T.swift': 'print("test output"); UIPasteboard.general.string = "x"\n',
            'Packages/P/.build/checkouts/D.swift': 'NSLog("dependency")\n',
            'App/README.md': 'http://example.invalid is documentation, not code\n',
        })
        self.assertEqual(surface.findings(root), [])

    def test_a_reviewed_allowance_that_no_longer_matches_is_reported(self):
        root = self.tree({STORE: '// no Keychain call left\n'})
        self.assertEqual(surface.findings(root), [f'{STORE}: stale allowance for keychain-call'])

    def test_an_allowance_covers_only_its_own_rule(self):
        root = self.tree({STORE: 'let s = SecItemAdd(q, nil)\nprint(s)\n'})
        self.assertEqual(surface.findings(root), [f'{STORE}:2: diagnostic-log'])

    def test_the_command_fails_on_a_finding_and_passes_when_clean(self):
        self.assertEqual(surface.main([str(self.tree({}))]), 0)
        self.assertEqual(surface.main([str(self.tree({'App/A.swift': 'debugPrint(x)\n'}))]), 1)


if __name__ == '__main__':
    unittest.main()
