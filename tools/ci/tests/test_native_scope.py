"""Real Git regressions for the conservative native allocation boundary."""

import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SOURCE = Path(__file__).resolve().parents[1] / "native_scope.py"
SPEC = importlib.util.spec_from_file_location("apple_native_scope", SOURCE)
scope = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = scope
SPEC.loader.exec_module(scope)


class NativeScopeTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.repo = Path(self.folder.name)
        self.command("init", "--quiet")
        self.command("config", "user.name", "Synthetic CI scope fixture")
        self.command("config", "user.email", "ci-fixture@example.invalid")
        self.command("config", "commit.gpgsign", "false")
        # Finish fixture-owned maintenance before TemporaryDirectory cleanup.
        self.command("config", "maintenance.autoDetach", "false")
        self.write("README.md", "Synthetic documentation\n")
        self.write("Sources/Value.swift", "struct Value {}\n")
        self.initial = self.commit()

    def command(self, *args, input=None):
        return subprocess.check_output(["git", *args], cwd=self.repo, input=input,
                                       stderr=subprocess.PIPE).decode().strip()

    def write(self, path, text):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def commit(self):
        self.command("add", "--all")
        self.command("commit", "--quiet", "--allow-empty", "-m", "Synthetic scope input")
        return self.command("rev-parse", "HEAD")

    def push(self, head=None, before=None, job=""):
        return scope.choose(self.repo, event="push", head=head or self.command("rev-parse", "HEAD"),
                            before=before or self.initial, job=job)

    def test_native_workflow_bindings_and_single_regression_owner(self):
        self.assertEqual(set(scope.NATIVE_WORKFLOWS.values()), set(scope.JOB_INPUTS))
        self.assertFalse(set(scope.SCOPED_INPUTS) & scope.NON_NATIVE_PATHS)
        regression_owners = []
        for path, owner in scope.NATIVE_WORKFLOWS.items():
            workflow = (SOURCE.parents[2] / path).read_text()
            self.assertEqual([line.strip() for line in workflow.splitlines() if "APPLE_CI_JOB:" in line],
                             [f"APPLE_CI_JOB: {owner}"])
            self.assertIn("run: python3 tools/ci/native_scope.py", workflow)
            self.assertIn("needs.scope.result != 'success' || needs.scope.outputs.native_required != 'false'",
                          workflow)
            if "test_native_scope.py" in workflow:
                regression_owners.append(owner)
        self.assertEqual(regression_owners, ["macos-core"])

    def test_regular_documentation_push_skips_native(self):
        for path in ["README.md", "docs/acceptance/issue-33-draft-snapshot-boundary.md",
                     "App/README.md", "App/UI_JOURNEY.md",
                     "Packages/PlannerData/README.md", "tools/conformance/README.md",
                     "docs/validation/issue-113-policy.md", "docs/validation/submission-sdk.md"]:
            self.write(path, "Changed synthetic documentation\n")
        result = self.push(self.commit())
        self.assertFalse(result.native_required)
        self.assertEqual(result.changed_files, 8)

    def test_pr_uses_exact_test_merge_against_its_base(self):
        self.write("docs/REPOSITORY_SCOPE.md", "Synthetic PR\n")
        topic = self.commit()
        tree = self.command("rev-parse", "HEAD^{tree}")
        merge = self.command("commit-tree", tree, "-p", self.initial, "-p", topic,
                             input=b"Synthetic test merge\n")
        self.command("checkout", "--quiet", "--detach", merge)
        result = scope.choose(self.repo, event="pull_request", head=merge, base=self.initial)
        self.assertFalse(result.native_required)
        self.assertTrue(scope.choose(self.repo, event="pull_request", head=merge, base=topic).native_required)
        self.assertTrue(scope.choose(self.repo, event="pull_request", head=topic, base=self.initial).native_required)

    def test_code_after_more_than_three_thousand_docs_still_runs(self):
        for index in range(3_005):
            self.write(f"docs/case-{index:04}.md", "Synthetic\n")
        self.write("Sources/Value.swift", "struct ChangedValue {}\n")
        result = self.push(self.commit())
        self.assertTrue(result.native_required)
        self.assertEqual(result.changed_files, 3_006)

    def test_markdown_fixture_is_not_documentation(self):
        self.write("Packages/PlannerUI/Tests/Fixtures/input.md", "Fixture input\n")
        self.assertTrue(self.push(self.commit()).native_required)

    def test_unknown_markdown_in_document_directories_still_runs(self):
        previous = self.initial
        for path in ["normative.md", "docs/validation/new-contract.md", "tools/bundle/README.md"]:
            with self.subTest(path=path):
                self.write(path, "Unreviewed Markdown input\n")
                head = self.commit()
                self.assertTrue(self.push(head, before=previous).native_required)
                previous = head

    def test_source_renamed_to_markdown_still_runs(self):
        (self.repo / "docs").mkdir()
        self.command("mv", "Sources/Value.swift", "docs/REPOSITORY_SCOPE.md")
        self.assertTrue(self.push(self.commit()).native_required)

    def test_deleted_source_still_runs(self):
        (self.repo / "Sources/Value.swift").unlink()
        self.assertTrue(self.push(self.commit()).native_required)

    def test_deleted_regular_documentation_can_skip(self):
        (self.repo / "README.md").unlink()
        self.assertFalse(self.push(self.commit()).native_required)

    def test_executable_markdown_still_runs(self):
        os.chmod(self.repo / "README.md", 0o755)
        self.assertTrue(self.push(self.commit()).native_required)

    def test_existing_source_symlink_prevents_doc_skip(self):
        (self.repo / "Sources/Indirect.swift").symlink_to("../README.md")
        linked = self.commit()
        self.write("README.md", "struct MarkdownBackedSource {}\n")
        self.assertTrue(self.push(self.commit(), before=linked).native_required)

    def test_submodule_prevents_doc_skip(self):
        self.command("update-index", "--add", "--cacheinfo", f"160000,{self.initial},Vendor/Dependency")
        self.command("commit", "--quiet", "-m", "Synthetic gitlink")
        linked = self.command("rev-parse", "HEAD")
        self.write("README.md", "Changed documentation\n")
        self.assertTrue(self.push(self.commit(), before=linked).native_required)

    def test_newline_path_cannot_impersonate_a_known_document(self):
        self.write("docs/line\nbreak.md", "Synthetic\n")
        result = self.push(self.commit())
        self.assertTrue(result.native_required)
        self.assertEqual(result.changed_files, 1)

    def test_unknown_events_empty_changes_and_bad_revisions_run(self):
        self.assertTrue(self.push().native_required)
        self.assertTrue(scope.choose(self.repo, event="workflow_dispatch", head=self.initial).native_required)
        self.assertTrue(scope.choose(self.repo, event="push", head=self.initial, before="0" * 40).native_required)
        self.assertTrue(scope.choose(self.repo, event="push", head=self.initial, before="f" * 40).native_required)
        self.assertTrue(scope.choose(self.repo, event="push", head="--help", before=self.initial).native_required)

    def test_divergent_push_and_checkout_mismatch_run(self):
        self.write("docs/one.md", "One\n")
        other = self.commit()
        self.command("checkout", "--quiet", "--detach", self.initial)
        self.write("docs/two.md", "Two\n")
        latest = self.commit()
        self.assertTrue(self.push(latest, before=other).native_required)
        self.assertTrue(self.push(other).native_required)

    def test_real_cli_reports_scope_and_boolean_output(self):
        self.write("docs/validation/native-scope.md", "Synthetic CLI\n")
        head = self.commit()
        output = self.repo / "output.txt"
        env = dict(os.environ, APPLE_CI_EVENT="push", APPLE_CI_HEAD=head,
                   APPLE_CI_BEFORE=self.initial, GITHUB_OUTPUT=str(output))
        result = subprocess.run([sys.executable, str(SOURCE)], cwd=self.repo, env=env,
                                check=True, capture_output=True, text=True)
        self.assertIn('"native_required": false', result.stdout)
        self.assertEqual(output.read_text(), "native_required=false\n")


class AuditedPackageScopeTests(unittest.TestCase):
    command = NativeScopeTests.command
    push = NativeScopeTests.push
    write = NativeScopeTests.write
    commit = NativeScopeTests.commit
    # Independent expected matrix from workflows, package tests, maintenance
    # archives, EvidenceHarness and app builds.
    affected = {
        "PlannerCore": {"macos-core", "macos-transfer", "native-ui", "macos-catalog-maintenance",
                        "submission-sdk"},
        "PlannerData": {"macos-core", "macos-storage", "macos-transfer", "native-ui",
                        "macos-catalog-maintenance", "submission-sdk"},
        "PlannerTransfer": {"macos-core", "macos-transfer", "native-ui",
                            "macos-catalog-maintenance", "submission-sdk"},
        "PlannerCatalog": {"macos-core", "macos-catalog-cache", "macos-transfer",
                           "native-ui", "macos-catalog-maintenance", "submission-sdk"},
        "PlannerUI": {"macos-core", "native-ui", "submission-sdk"},
        "PlannerConformance": {"macos-transfer"},
    }
    packages = tuple(affected)

    def setUp(self):
        NativeScopeTests.setUp(self)
        for package in self.packages:
            self.write(f"Packages/{package}/Package.swift", "// Synthetic fixed dependencies\n")
            self.write(f"Packages/{package}/Sources/Value.swift", "struct Value {}\n")
            self.write(f"Packages/{package}/Tests/Fixtures/value.json", '{"synthetic": true}\n')
        for path in ("App/Planner.xcodeproj/project.pbxproj",
                     "App/Planner.xcodeproj/xcshareddata/xcschemes/Planner.xcscheme",
                     "App/scripts/launch.py", *scope.SCOPED_INPUTS,
                     "tools/storage/replay.py", "tools/conformance/mutations.py"):
            self.write(path, "Synthetic fixed native input\n")
        source = self.commit()
        leaves = {}
        for row in subprocess.check_output(["git", "ls-tree", "-r", "-z", source], cwd=self.repo).split(b"\0"):
            if row:
                fields, path = row.decode().split("\t", 1)
                leaves[path] = fields.split()
        dependencies = {f"Packages/{package}/Package.swift" for package in self.packages} | {
            "App/Planner.xcodeproj/project.pbxproj",
            "App/Planner.xcodeproj/xcshareddata/xcschemes/Planner.xcscheme",
        }
        jobs = {job: {} for job in {item for items in self.affected.values() for item in items}}
        for package, affected in self.affected.items():
            root = f"Packages/{package}"
            entry = ["040000", "tree", self.command("rev-parse", source + ":" + root)]
            for job in affected:
                jobs[job][root] = entry
        self.audit = {
            "version": 1, "source_revision": source,
            "dependencies": {path: leaves[path] for path in dependencies},
            "repository_inputs": {path: entry for path, entry in leaves.items()
                                  if not path.startswith("Packages/") and path != "README.md"},
            "jobs": jobs,
        }
        self.save_audit()
        self.initial = self.commit()

    def save_audit(self):
        self.write("tools/ci/native-inputs.json", json.dumps(self.audit, sort_keys=True) + "\n")

    def decide(self, job="macos-storage", before=None, head=None):
        return scope.choose(self.repo, event="push", job=job,
                            head=head or self.command("rev-parse", "HEAD"), before=before or self.initial)

    def change_package(self, package="PlannerCore"):
        self.write(f"Packages/{package}/Sources/Value.swift", "struct ChangedValue {}\n")
        return self.commit()

    def assert_all_native(self, before=None):
        for job in self.audit["jobs"]:
            with self.subTest(job=job):
                self.assertTrue(self.decide(job, before).native_required)

    def test_unreviewed_and_shared_inputs_alongside_metadata_run_native(self):
        for path in (".github/workflows/pullfrog-new.yml", ".github/scripts/other.py", "App/submission-toolchain.json",
                     "docs/acceptance/issues.json", "tools/ci/native_scope.py", "tools/ci/native-inputs.json",
                     "tools/ci/tests/test_native_scope.py", "tools/conformance/swift_mutations.py",
                     "tools/conformance/cross-client-lock.json", "App/scripts/toolchain.py"):
            with self.subTest(path=path):
                self.command("reset", "--hard", self.initial)
                self.write(".github/workflows/pullfrog.yml", "Updated review\n")
                self.write(path, "Also changed\n")
                self.assertTrue(self.push(self.commit(), job="macos-core").native_required)

    def test_metadata_mode_changes_and_renames_cannot_hide_inputs(self):
        path = ".github/scripts/pullfrog_final.py"
        self.write(path, "Script\n")
        os.chmod(self.repo / path, 0o755)
        self.assertTrue(self.push(self.commit(), job="macos-core").native_required)
        self.command("reset", "--hard", self.initial)
        (self.repo / path).parent.mkdir(parents=True, exist_ok=True)
        self.command("mv", "Sources/Value.swift", path)
        self.assertTrue(self.push(self.commit(), job="native-ui").native_required)

    def test_review_and_linux_only_changes_skip_native_on_push_and_test_merge(self):
        for path in (".github/scripts/pullfrog_final.py", ".github/workflows/pullfrog-routine.yml",
                     ".github/workflows/brand-check.yml", "tools/conformance/client_locks.py",
                     "tools/acceptance/tests/test_vocab_glossary.py", "docs/images/banner.png",
                     "docs/validation/issue-116-store-metadata.md", "README.md"):
            self.write(path, "Synthetic repository input\n")
        topic = self.commit()
        for job in scope.JOB_INPUTS:
            self.assertFalse(self.push(topic, job=job).native_required)
        self.assertTrue(self.push(topic, job="unknown").native_required)
        merge = self.command("commit-tree", self.command("rev-parse", "HEAD^{tree}"),
                             "-p", self.initial, "-p", topic, input=b"Synthetic review change\n")
        self.command("checkout", "--quiet", "--detach", merge)
        for job in scope.JOB_INPUTS:
            self.assertFalse(scope.choose(self.repo, event="pull_request", head=merge,
                                          base=self.initial, job=job).native_required)

    def test_in_place_workflow_edits_run_each_owner_only(self):
        base = self.initial
        for path, owner in scope.NATIVE_WORKFLOWS.items():
            self.command("reset", "--hard", base)
            self.write(path, "Updated workflow\n")
            self.write("README.md", "Updated notes\n")
            head = self.commit()
            for job in (*scope.JOB_INPUTS, "unknown", ""):
                with self.subTest(path=path, job=job):
                    self.assertEqual(self.push(head, base, job).native_required,
                                     job == owner or job not in scope.JOB_INPUTS)

    def test_multiple_workflows_additions_removals_and_mixed_packages(self):
        paths = (".github/workflows/native-ui.yml", ".github/workflows/swift-storage.yml")
        base = self.initial
        for path in paths:
            self.write(path, "Updated workflow\n")
        head = self.commit()
        for job in scope.JOB_INPUTS:
            self.assertEqual(self.push(head, base, job).native_required, job in {"native-ui", "macos-storage"})
        self.write("Packages/PlannerCatalog/Tests/Probe.swift", "struct Probe {}\n")
        self.assertTrue(self.push(self.commit(), base, "macos-core").native_required)
        self.command("reset", "--hard", base)
        (self.repo / paths[0]).unlink()
        removed = self.commit()
        self.assertTrue(self.push(removed, base, "macos-core").native_required)
        self.write(paths[0], "Added workflow\n")
        self.assertTrue(self.push(self.commit(), removed, "macos-core").native_required)

    def test_standalone_native_file_consumers(self):
        expected = {
            "App/PlannerApp.swift": {"native-ui", "submission-sdk"},
            "App/scripts/simulator-smoke.py": {"native-ui", "submission-sdk"},
            "App/scripts/tests/test_simulator_smoke.py": {"native-ui", "submission-sdk"},
            "tools/storage/crash_replay.py": {"macos-storage"},
            "tools/storage/pending_write_replay.py": {"macos-storage"},
            "tools/storage/tests/test_crash_replay.py": {"macos-storage"},
            "tools/conformance/consumer_receipts.py": {"macos-storage", "macos-transfer"},
            "tools/conformance/qualify_evidence_rendering.py": {"macos-core", "native-ui"},
            "tools/evidence-rendering/EvidenceHarnessApp.swift": {"macos-core", "native-ui"},
            "tools/evidence-rendering/EvidenceRenderingTests.swift": {"macos-core", "native-ui"},
        }
        self.assertEqual(set(expected), set(scope.SCOPED_INPUTS) - set(scope.NATIVE_WORKFLOWS))
        for path, consumers in expected.items():
            self.command("reset", "--hard", self.initial)
            self.write(path, "Updated native input\n")
            head = self.commit()
            for job in scope.JOB_INPUTS:
                with self.subTest(path=path, job=job):
                    self.assertEqual(self.decide(job, head=head).native_required, job in consumers)

    def test_earlier_reader_changes_prevent_metadata_skip_for_their_consumers(self):
        for path in (".github/workflows/native-ui.yml", "App/scripts/simulator-smoke.py"):
            with self.subTest(path=path):
                self.command("reset", "--hard", self.initial)
                self.write(path, "New reader\n")
                before = self.commit()
                self.write(".github/scripts/pullfrog_final.py", "Updated publisher\n")
                head = self.commit()
                self.assertTrue(self.decide("native-ui", before, head).native_required)
                self.assertFalse(self.decide("macos-core", before, head).native_required)

    def test_missing_audit_retains_native_for_metadata_and_other_workflows(self):
        self.command("rm", "tools/ci/native-inputs.json")
        before = self.commit()
        self.write(".github/scripts/pullfrog_routine.py", "Updated publisher\n")
        self.assertTrue(self.decide("macos-core", before, self.commit()).native_required)
        self.write(".github/workflows/native-ui.yml", "Updated workflow\n")
        self.assertTrue(self.decide("macos-core", before, self.commit()).native_required)

    def test_new_package_or_shared_reader_prevents_a_later_standalone_skip(self):
        for reader in ("Packages/PlannerCore/Tests/Reader.swift", "tools/conformance/mutations.py",
                       "Packages/PlannerCore/Package.swift"):
            for target in ("App/PlannerApp.swift", ".github/scripts/pullfrog_final.py",
                           ".github/workflows/swift-storage.yml"):
                with self.subTest(reader=reader, target=target):
                    self.command("reset", "--hard", self.initial)
                    self.write(reader, f"Reader now depends on {target}\n")
                    before = self.commit()
                    self.write(target, "Revised independently\n")
                    head = self.commit()
                    self.assertTrue(self.decide("macos-core", before, head).native_required)
                    self.assertEqual(self.decide("macos-catalog-cache", before, head).native_required,
                                     not reader.endswith("Reader.swift"))

    def test_all_package_dependency_combinations(self):
        self.assertEqual(set(self.audit["jobs"]), set(scope.JOB_INPUTS))
        for package, affected in self.affected.items():
            self.command("reset", "--hard", self.initial)
            self.change_package(package)
            for job in self.audit["jobs"]:
                with self.subTest(package=package, job=job):
                    result = self.decide(job)
                    self.assertEqual(result.native_required, job in affected)
                    self.assertEqual(result.changed_files, 1)

    def test_legacy_transfer_test_closure_with_refreshed_pins_is_rejected(self):
        # The accepted Transfer target now links Core and Catalog. A refresh
        # that pins the current manifests but retains the old two-tree closure
        # must not allow their changes to skip the Transfer test job.
        original = json.dumps(self.audit)
        for package in ("PlannerCore", "PlannerCatalog"):
            with self.subTest(package=package):
                self.command("reset", "--hard", self.initial)
                self.audit = json.loads(original)
                self.audit["jobs"]["macos-transfer"].pop("Packages/PlannerCore")
                self.audit["jobs"]["macos-transfer"].pop("Packages/PlannerCatalog")
                self.save_audit()
                refreshed = self.commit()
                self.change_package(package)
                self.assertTrue(self.decide("macos-transfer", refreshed).native_required)

    def test_transfer_test_dependencies_include_added_and_deleted_resources(self):
        for package in ("PlannerCore", "PlannerCatalog"):
            for action in ("add", "delete"):
                with self.subTest(package=package, action=action):
                    self.command("reset", "--hard", self.initial)
                    if action == "add":
                        self.write(f"Packages/{package}/Tests/Fixtures/extra.md",
                                   "Synthetic test resource\n")
                    else:
                        (self.repo / f"Packages/{package}/Tests/Fixtures/value.json").unlink()
                    self.commit()
                    self.assertTrue(self.decide("macos-transfer").native_required)
                    self.assertFalse(self.decide("macos-storage").native_required)
                    self.assertTrue(self.decide("native-ui").native_required)

    def test_legacy_rendering_closures_with_refreshed_pins_are_rejected(self):
        # Current workflows render the UI through EvidenceHarness. Refreshing
        # only hashes must not resurrect the older package-only job closures.
        original = json.dumps(self.audit)
        for job, package in (("macos-core", "PlannerUI"),
                             ("macos-core", "PlannerData"),
                             ("macos-core", "PlannerCatalog"),
                             ("macos-core", "PlannerTransfer"),
                             ("native-ui", "PlannerCore"),
                             ("native-ui", "PlannerCatalog"),
                             ("native-ui", "PlannerTransfer")):
            with self.subTest(job=job, package=package):
                self.command("reset", "--hard", self.initial)
                self.audit = json.loads(original)
                self.audit["jobs"]["macos-core"].pop("Packages/PlannerUI", None)
                self.audit["jobs"]["macos-core"].pop("Packages/PlannerData", None)
                self.audit["jobs"]["macos-core"].pop("Packages/PlannerCatalog", None)
                self.audit["jobs"]["macos-core"].pop("Packages/PlannerTransfer", None)
                self.audit["jobs"]["native-ui"].pop("Packages/PlannerCore", None)
                self.audit["jobs"]["native-ui"].pop("Packages/PlannerCatalog", None)
                self.audit["jobs"]["native-ui"].pop("Packages/PlannerTransfer", None)
                self.save_audit()
                refreshed = self.commit()
                self.change_package(package)
                self.assertTrue(self.decide(job, refreshed).native_required)

    def test_rendering_dependencies_include_added_and_deleted_resources(self):
        for job, package in (("macos-core", "PlannerUI"),
                             ("macos-core", "PlannerData"),
                             ("macos-core", "PlannerCatalog"),
                             ("macos-core", "PlannerTransfer"),
                             ("native-ui", "PlannerCore"),
                             ("native-ui", "PlannerCatalog"),
                             ("native-ui", "PlannerTransfer")):
            for action in ("add", "delete"):
                with self.subTest(job=job, package=package, action=action):
                    self.command("reset", "--hard", self.initial)
                    if action == "add":
                        self.write(f"Packages/{package}/Tests/Fixtures/rendering.json",
                                   '{"synthetic": "rendering input"}\n')
                    else:
                        (self.repo / f"Packages/{package}/Tests/Fixtures/value.json").unlink()
                    self.commit()
                    self.assertTrue(self.decide(job).native_required)
                    if package != "PlannerCatalog":
                        self.assertFalse(self.decide("macos-catalog-cache").native_required)

    def test_added_test_resource_is_part_of_entire_package_tree(self):
        self.write("Packages/PlannerCore/Tests/NewTests/extra.md", "Synthetic executable test input\n")
        self.commit()
        self.assertTrue(self.decide("macos-core").native_required)
        self.assertFalse(self.decide("macos-storage").native_required)

    def test_deleted_resource_and_renamed_source_are_not_lost(self):
        (self.repo / "Packages/PlannerCore/Tests/Fixtures/value.json").unlink()
        self.command("mv", "Packages/PlannerCore/Sources/Value.swift", "Packages/PlannerCore/Sources/New.swift")
        self.commit()
        result = self.decide("macos-core")
        self.assertTrue(result.native_required)
        self.assertEqual(result.changed_files, 3)
        self.assertFalse(self.decide("macos-storage").native_required)

    def test_mixed_known_documentation_and_package_change(self):
        self.write("README.md", "Updated explanation\n")
        self.write(".github/scripts/pullfrog_final.py", "Updated publisher\n")
        self.change_package()
        self.assertFalse(self.decide().native_required)
        self.assertTrue(self.decide("macos-core").native_required)
        self.assertEqual(self.decide().changed_files, 3)

    def test_changed_or_previously_drifted_manifests_run_all_jobs(self):
        for path in self.audit["dependencies"]:
            with self.subTest(path=path):
                self.command("reset", "--hard", self.initial)
                original = (self.repo / path).read_text()
                self.write(path, "Changed dependency closure\n")
                drifted = self.commit()
                self.assert_all_native()
                self.change_package()
                self.assert_all_native(before=drifted)
                self.command("reset", "--hard", drifted)
                self.write(path, original)
                self.commit()
                self.assert_all_native(before=drifted)

    def test_previously_changed_test_reader_keeps_its_job_running(self):
        self.write("Packages/PlannerCore/Tests/Reader.swift", 'let input = "../PlannerCatalog/fixture"\n')
        previous = self.commit()
        self.change_package("PlannerCatalog")
        self.assertTrue(self.decide("macos-core", previous).native_required)
        self.assertFalse(self.decide("macos-storage", previous).native_required)

    def test_restored_package_still_checks_previous_endpoint(self):
        previous = self.change_package()
        self.write("Packages/PlannerCore/Sources/Value.swift", "struct Value {}\n")
        self.commit()
        self.assertTrue(self.decide("macos-core", previous).native_required)
        self.assertFalse(self.decide("macos-storage", previous).native_required)

    def test_unknown_paths_and_package_prefix_lookalikes_run_all(self):
        for path in ("Packages/PlannerCoreExtra/Source.swift", "Packages/New/Package.swift",
                     "packages/PlannerCore/Source.swift", "docs/new-input.md", ".gitattributes"):
            with self.subTest(path=path):
                self.command("reset", "--hard", self.initial)
                # Preserve exact Git spelling on case-insensitive filesystems.
                blob = self.command("hash-object", "-w", "--stdin", input=b"Unknown input\n")
                self.command("update-index", "--add", "--cacheinfo", f"100644,{blob},{path}")
                self.command("commit", "--quiet", "-m", "Synthetic exact-path scope input")
                self.assertEqual(self.command("diff", "--name-only", self.initial, "HEAD"), path)
                self.assert_all_native()

    def test_prior_external_input_drift_cannot_hide_in_package_only_diff(self):
        for path in (".gitattributes", ".github/workflows/native-ui.yml", "App/scripts/launch.py",
                     "tools/storage/replay.py", "tools/conformance/mutations.py"):
            with self.subTest(path=path):
                self.command("reset", "--hard", self.initial)
                self.write(path, "Changed surrounding input\n")
                previous = self.commit()
                self.change_package()
                self.assert_all_native(before=previous)

    def test_executable_newline_and_symlink_package_inputs_run_all(self):
        self.change_package()
        os.chmod(self.repo / "Packages/PlannerCore/Sources/Value.swift", 0o755)
        self.commit()
        self.assert_all_native()
        self.command("reset", "--hard", self.initial)
        self.write("Packages/PlannerCore/Sources/new\nline.swift", "Synthetic\n")
        self.commit()
        self.assert_all_native()
        self.command("reset", "--hard", self.initial)
        (self.repo / "Packages/PlannerCore/Sources/Indirect.swift").symlink_to("../../../README.md")
        previous = self.commit()
        self.change_package("PlannerCatalog")
        self.assert_all_native(before=previous)

    def test_submodule_and_source_type_change_run_all(self):
        self.command("update-index", "--add", "--cacheinfo", f"160000,{self.initial},Packages/PlannerCore/Vendor")
        self.command("commit", "--quiet", "-m", "Synthetic package gitlink")
        self.assert_all_native()
        self.command("reset", "--hard", self.initial)
        target = self.repo / "Packages/PlannerCore/Sources/Value.swift"
        target.unlink()
        target.symlink_to("../../../README.md")
        self.commit()
        self.assert_all_native()

    def test_missing_and_unknown_job_identity_keep_native(self):
        self.change_package()
        for job in ("", "macos", "macos-storage\n", "--help"):
            self.assertTrue(self.decide(job).native_required)

    def test_missing_audit_does_not_use_an_untracked_working_copy(self):
        self.command("rm", "tools/ci/native-inputs.json")
        previous = self.commit()
        self.change_package()
        self.save_audit()
        self.assert_all_native(before=previous)

    def test_modified_working_copy_cannot_replace_tracked_audit(self):
        self.change_package()
        self.write("tools/ci/native-inputs.json", "This is not the committed Git blob\n")
        self.assertFalse(self.decide().native_required)

    def test_malformed_duplicate_oversized_and_incomplete_audits_run(self):
        invalid = ["{}", "[]", '{"version":1,"version":1}', "[" * 1000,
                   " " * (scope.MAX_AUDIT_BYTES + 1)]
        for raw in invalid:
            with self.subTest(raw=raw[:40]):
                self.command("reset", "--hard", self.initial)
                self.write("tools/ci/native-inputs.json", raw)
                previous = self.commit()
                self.change_package()
                self.assert_all_native(before=previous)

    def test_corrupted_pins_and_omitted_inputs_do_not_select_a_skip(self):
        original = json.dumps(self.audit)
        mutations = [
            lambda a: a.update(version=True),
            lambda a: a.update(source_revision="f" * 40),
            lambda a: a["jobs"]["native-ui"].pop("Packages/PlannerData"),
            lambda a: a["jobs"]["macos-transfer"].pop("Packages/PlannerConformance"),
            lambda a: a["jobs"]["macos-catalog-maintenance"].pop("Packages/PlannerTransfer"),
            lambda a: a["jobs"]["submission-sdk"].pop("Packages/PlannerUI"),
            lambda a: a["dependencies"].pop("Packages/PlannerData/Package.swift"),
            lambda a: a["repository_inputs"].pop("App/scripts/launch.py"),
            lambda a: a["repository_inputs"]["App/scripts/launch.py"].__setitem__(2, "0" * 40),
            lambda a: a["jobs"]["macos-storage"]["Packages/PlannerData"].__setitem__(1, "blob"),
        ]
        for index, mutate in enumerate(mutations):
            with self.subTest(mutation=index):
                self.command("reset", "--hard", self.initial)
                self.audit = json.loads(original)
                mutate(self.audit)
                self.save_audit()
                previous = self.commit()
                self.change_package()
                self.assert_all_native(before=previous)
        self.audit = json.loads(original)

    def test_package_only_exact_pr_merge_and_cli(self):
        topic = self.change_package()
        tree = self.command("rev-parse", "HEAD^{tree}")
        merge = self.command("commit-tree", tree, "-p", self.initial, "-p", topic,
                             input=b"Synthetic audited PR merge\n")
        self.command("checkout", "--quiet", "--detach", merge)
        result = scope.choose(self.repo, event="pull_request", head=merge, base=self.initial, job="macos-storage")
        self.assertFalse(result.native_required)
        output = self.repo / "output.txt"
        env = dict(os.environ, APPLE_CI_EVENT="pull_request", APPLE_CI_HEAD=merge,
                   APPLE_CI_BASE=self.initial, APPLE_CI_JOB="macos-storage", GITHUB_OUTPUT=str(output))
        result = subprocess.run([sys.executable, str(SOURCE)], cwd=self.repo, env=env,
                                check=True, capture_output=True, text=True)
        self.assertFalse(json.loads(result.stdout)["native_required"])
        self.assertEqual(output.read_text(), "native_required=false\n")


if __name__ == "__main__":
    unittest.main()
