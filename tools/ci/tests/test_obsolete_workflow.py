"""Guard the privileged workflow boundary without executing expressions or network I/O."""
import ast
from pathlib import Path
import re
import unittest


WORKFLOW = Path(__file__).resolve().parents[3] / ".github/workflows/obsolete-pr-checks.yml"


def evaluate(expression, context):
    """Interpret only the boolean/comparison subset used by the actual job guard."""
    tree = ast.parse(expression.replace("&&", " and ").replace("||", " or "), mode="eval")

    def value(node):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            return node.value
        if isinstance(node, ast.Name) and node.id == "github":
            return context
        if isinstance(node, ast.Attribute):
            owner = value(node.value)
            return owner.get(node.attr, "") if isinstance(owner, dict) else ""
        if isinstance(node, ast.BoolOp) and isinstance(node.op, (ast.And, ast.Or)):
            parts = [bool(value(part)) for part in node.values]
            return all(parts) if isinstance(node.op, ast.And) else any(parts)
        if isinstance(node, ast.Compare) and len(node.ops) == 1 and isinstance(node.ops[0], ast.Eq):
            return value(node.left) == value(node.comparators[0])
        raise AssertionError("Unsupported workflow expression; review its trust boundary")

    return bool(value(tree.body))


class ObsoleteWorkflowTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workflow = WORKFLOW.read_text()
        cls.safety, cls.retire = cls.workflow.split("  safety-tests:\n", 1)[1].split("\n  retire:\n", 1)
        guard = re.search(r"^    if: >-\n((?:[ ]{6,}[^\n]+\n)+)", cls.retire, re.MULTILINE)
        if guard is None:
            raise AssertionError("Missing explicit maintenance job guard")
        cls.guard = " ".join(guard.group(1).split())

    def context(self, event):
        return {
            "repository": "Pick-Your-AI/pick-your-ai-apple",
            "ref": "refs/heads/main",
            "event_name": event,
            "event": {},
        }

    def test_closure_signal_is_unprivileged_and_uses_no_pr_inputs(self):
        signal = WORKFLOW.with_name("pr-closed.yml").read_text()
        self.assertIn("on:\n  pull_request:\n    types: [closed]\n    branches: [main]\n", signal)
        self.assertEqual(re.findall(r"(?m)^ *permissions: (.*)$", signal), ["{}"])
        self.assertNotIn("${{", signal)
        self.assertNotIn("uses:", signal)
        self.assertEqual(signal.split("    steps:\n", 1)[1].strip(), '- run: echo "PR closed"')

    def test_only_closure_and_contract_completions_schedule_maintenance(self):
        self.assertNotIn("pull_request_target", self.workflow)
        self.assertEqual(self.workflow.count("      - '.github/workflows/pr-closed.yml'"), 2)
        names = []
        for source in ("contract-preparation.yml", "pr-closed.yml"):
            text = WORKFLOW.with_name(source).read_text()
            names.append(re.search(r"(?m)^name: (.+)$", text).group(1))
        self.assertIn(f"  workflow_run:\n    workflows: {names!r}\n    types: [completed]\n", self.workflow)

    def test_closed_pr_metadata_cannot_authorize_either_pr_event(self):
        for event in ("pull_request", "pull_request_target"):
            for ref in ("refs/pull/12/merge", "refs/heads/main"):
                with self.subTest(event=event, ref=ref):
                    context = self.context(event)
                    context["ref"] = ref
                    context["event"] = {
                        "action": "closed", "pull_request": {"state": "closed", "base": {"ref": "main"}},
                    }
                    self.assertFalse(evaluate(self.guard, context))

    def test_existing_main_maintenance_events_remain_allowed(self):
        for event in ("push", "workflow_run", "workflow_dispatch"):
            with self.subTest(event=event):
                self.assertTrue(evaluate(self.guard, self.context(event)))

    def test_foreign_repositories_and_non_main_refs_are_rejected_for_every_event(self):
        for event in ("push", "workflow_run", "workflow_dispatch"):
            for key, rejected in (("repository", "someone/fork"), ("ref", "refs/heads/feature"), ("ref", "refs/tags/main")):
                with self.subTest(event=event, key=key, rejected=rejected):
                    context = self.context(event=event)
                    context[key] = rejected
                    self.assertFalse(evaluate(self.guard, context))

    def test_unknown_or_missing_event_context_is_rejected(self):
        self.assertFalse(evaluate(self.guard, self.context(event="issue_comment")))
        context = self.context("push")
        del context["event_name"]
        self.assertFalse(evaluate(self.guard, context))

    def test_both_jobs_use_only_pinned_checkout_and_immutable_event_sha(self):
        for job in (self.safety, self.retire):
            self.assertEqual(re.findall(r"uses: ([^\s]+)", job),
                             ["actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"])
            self.assertEqual(job.count("ref: ${{ github.sha }}"), 1)
            self.assertEqual(job.count("persist-credentials: false"), 1)
        self.assertEqual(re.findall(r"(?m)^        run: (.+)$", self.retire),
                         ["python3 tools/ci/retire_obsolete_pr_runs.py --apply"])
        self.assertEqual(set(re.findall(r"\$\{\{\s*([^}]+?)\s*\}\}", self.retire.split("    steps:\n", 1)[1])),
                         {"github.sha", "github.token"})
        self.assertIn("python3 -m unittest discover -s tools/ci/tests -p 'test_*obsolete*.py' -v", self.safety)
        self.assertIn("    needs: safety-tests", self.retire)

    def test_job_permissions_are_explicit_and_minimal(self):
        def permissions(job):
            match = re.search(r"^    permissions:\n((?:      [^\n]+\n)+)", job, re.MULTILINE)
            self.assertIsNotNone(match)
            return dict(line.strip().split(": ", 1) for line in match.group(1).splitlines())

        self.assertEqual(permissions(self.safety), {"contents": "read"})
        self.assertEqual(permissions(self.retire),
                         {"contents": "read", "pull-requests": "read", "actions": "write"})
        self.assertNotIn("GITHUB_TOKEN:", self.safety)
        self.assertNotIn("secrets.", self.workflow)


if __name__ == "__main__":
    unittest.main()
