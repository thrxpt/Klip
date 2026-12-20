import importlib.util
import subprocess
import tempfile
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).resolve().parent.parent / "next-version.py"
SPEC = importlib.util.spec_from_file_location("next_version", MODULE_PATH)
assert SPEC and SPEC.loader
next_version = importlib.util.module_from_spec(SPEC)
import sys

sys.modules["next_version"] = next_version
SPEC.loader.exec_module(next_version)


def make_commit(subject: str, body: str = "", sha: str = "abc1234") -> object:
    return next_version.classify_commit(sha, sha + "0" * 33, subject, body)


class SemVerAndClassificationTests(unittest.TestCase):
    def test_parse_semver_variants(self) -> None:
        v1, n1 = next_version.parse_semver("1.2.3")
        self.assertEqual((v1.major, v1.minor, v1.patch, v1.prerelease, n1), (1, 2, 3, None, "1.2.3"))

        v2, n2 = next_version.parse_semver("v1.2")
        self.assertEqual((v2.major, v2.minor, v2.patch, v2.prerelease, n2), (1, 2, 0, None, "1.2"))

        v3, n3 = next_version.parse_semver("v2.0.0-beta.2")
        self.assertTrue(v3.is_prerelease)
        self.assertEqual(n3, "2.0.0-beta.2")

        with self.assertRaises(next_version.ReleasePlanError):
            next_version.parse_semver("not-a-version")

    def test_select_previous_stable_tag_sorts_semver_and_skips_prerelease(self) -> None:
        tags = ["v1.2.0", "v1.10.0", "v1.11.0-beta.1", "v1.9.9"]
        result = next_version.select_previous_stable_tag(tags)
        self.assertIsNotNone(result)
        assert result is not None
        self.assertEqual(result[0], "v1.10.0")

    def test_select_previous_stable_tag_excludes_target_tag(self) -> None:
        tags = ["v1.2.0", "v1.1.4"]
        result = next_version.select_previous_stable_tag(tags, exclude_tag="v1.2.0")
        assert result is not None
        self.assertEqual(result[0], "v1.1.4")

    def test_classify_and_recommend_bump(self) -> None:
        base = next_version.SemVer(1, 2, 0)
        self.assertEqual(
            next_version.recommend_bump(base, [make_commit("feat(core): add typo fixer")])[0],
            "minor",
        )
        self.assertEqual(
            next_version.recommend_bump(base, [make_commit("fix(app): guard nil")])[0],
            "patch",
        )
        self.assertEqual(
            next_version.recommend_bump(base, [make_commit("chore(ci): bump checkout")])[0],
            "patch",
        )
        self.assertEqual(
            next_version.recommend_bump(base, [make_commit("feat!: drop macOS 13")])[0],
            "major",
        )
        self.assertEqual(
            next_version.recommend_bump(
                base, [make_commit("refactor: rename API", body="BREAKING CHANGE: removed old flag")]
            )[0],
            "major",
        )
        pre_one = next_version.SemVer(0, 4, 2)
        self.assertEqual(
            next_version.recommend_bump(pre_one, [make_commit("feat!: change format")])[0],
            "minor",
        )


class ResolvePlanTests(unittest.TestCase):
    def test_auto_bump_recommends_minor_for_feat(self) -> None:
        plan = next_version.resolve_plan(
            event_name="workflow_dispatch",
            head_sha="1111111" + "a" * 33,
            merged_tags=["v1.2.0"],
            commits_loader=lambda _prev: [make_commit("feat(core): add TypoCorrector")],
            tag_commit_lookup=lambda _tag: None,
            bump="auto",
        )
        self.assertEqual(plan.version, "1.3.0")
        self.assertEqual(plan.tag, "v1.3.0")
        self.assertEqual(plan.bump_applied, "minor")
        self.assertTrue(plan.should_release)
        self.assertTrue(plan.publish_channels)
        self.assertEqual(
            plan.candidates,
            {"patch": "1.2.1", "minor": "1.3.0", "major": "2.0.0"},
        )

    def test_auto_bump_fails_with_no_new_commits_on_real_dispatch(self) -> None:
        with self.assertRaises(next_version.ReleasePlanError):
            next_version.resolve_plan(
                event_name="workflow_dispatch",
                head_sha="1111111" + "a" * 33,
                merged_tags=["v1.2.0"],
                commits_loader=lambda _prev: [],
                tag_commit_lookup=lambda _tag: None,
                bump="auto",
                is_dry_run=False,
            )

    def test_dry_run_warns_instead_of_failing_when_no_commits(self) -> None:
        plan = next_version.resolve_plan(
            event_name="workflow_dispatch",
            head_sha="1111111" + "a" * 33,
            merged_tags=["v1.2.0"],
            commits_loader=lambda _prev: [],
            tag_commit_lookup=lambda _tag: None,
            bump="auto",
            is_dry_run=True,
        )
        self.assertFalse(plan.should_release)
        self.assertFalse(plan.publish_channels)
        self.assertTrue(any("No new commits" in w for w in plan.warnings))

    def test_explicit_prerelease_and_draft_skip_channels(self) -> None:
        pre = next_version.resolve_plan(
            event_name="workflow_dispatch",
            head_sha="1111111" + "a" * 33,
            merged_tags=["v1.2.0"],
            commits_loader=lambda _prev: [make_commit("feat: preview")],
            tag_commit_lookup=lambda _tag: None,
            bump="minor",
            input_version="v1.3.0-beta.1",
        )
        self.assertEqual(pre.version, "1.3.0-beta.1")
        self.assertTrue(pre.is_prerelease)
        self.assertTrue(pre.should_release)
        self.assertFalse(pre.publish_channels)

        draft = next_version.resolve_plan(
            event_name="workflow_dispatch",
            head_sha="1111111" + "a" * 33,
            merged_tags=["v1.2.0"],
            commits_loader=lambda _prev: [make_commit("feat: preview")],
            tag_commit_lookup=lambda _tag: None,
            bump="auto",
            is_draft=True,
        )
        self.assertTrue(draft.is_draft)
        self.assertTrue(draft.should_release)
        self.assertFalse(draft.publish_channels)

    def test_existing_tag_on_other_commit_blocks_dispatch_but_allows_same_head(self) -> None:
        head = "a" * 40
        other = "b" * 40
        with self.assertRaises(next_version.ReleasePlanError):
            next_version.resolve_plan(
                event_name="workflow_dispatch",
                head_sha=head,
                merged_tags=["v1.2.0"],
                commits_loader=lambda _prev: [make_commit("fix: oops")],
                tag_commit_lookup=lambda _tag: other,
                input_version="1.2.1",
            )

        rerun = next_version.resolve_plan(
            event_name="workflow_dispatch",
            head_sha=head,
            merged_tags=["v1.2.0"],
            commits_loader=lambda _prev: [],
            tag_commit_lookup=lambda _tag: head,
            input_version="1.2.0",
        )
        self.assertEqual(rerun.tag, "v1.2.0")
        self.assertTrue(any("idempotently" in w for w in rerun.warnings))

    def test_push_event_excludes_pushed_tag_from_previous_lookup(self) -> None:
        plan = next_version.resolve_plan(
            event_name="push",
            head_sha="a" * 40,
            merged_tags=["v1.2.0", "v1.3.0"],
            commits_loader=lambda prev: [make_commit(f"feat: from {prev}")],
            tag_commit_lookup=lambda _tag: "a" * 40,
            pushed_tag="v1.3.0",
        )
        self.assertEqual(plan.previous_tag, "v1.2.0")
        self.assertEqual(plan.tag, "v1.3.0")
        self.assertEqual(plan.bump_applied, "tag")
        self.assertTrue(plan.publish_channels)

    def test_manual_bump_records_auto_recommendation(self) -> None:
        plan = next_version.resolve_plan(
            event_name="workflow_dispatch",
            head_sha="a" * 40,
            merged_tags=["v1.2.0"],
            commits_loader=lambda _prev: [make_commit("feat: big thing")],
            tag_commit_lookup=lambda _tag: None,
            bump="patch",
        )
        self.assertEqual(plan.version, "1.2.1")
        self.assertIn("auto recommended minor", plan.bump_reason)


class GitIntegrationTests(unittest.TestCase):
    def _git(self, cwd: Path, *args: str) -> str:
        res = subprocess.run(
            ["git", "-C", str(cwd), *args],
            check=True,
            text=True,
            capture_output=True,
        )
        return res.stdout.strip()

    def test_annotated_tag_and_multiline_breaking_body(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            self._git(repo, "init")
            self._git(repo, "config", "user.name", "Test")
            self._git(repo, "config", "user.email", "test@example.com")

            (repo / "file.txt").write_text("one\n", encoding="utf-8")
            self._git(repo, "add", "file.txt")
            self._git(repo, "commit", "-m", "feat: initial")
            self._git(repo, "tag", "-a", "v1.0.0", "-m", "Release v1.0.0")

            (repo / "file.txt").write_text("two\n", encoding="utf-8")
            self._git(repo, "add", "file.txt")
            self._git(
                repo,
                "commit",
                "-m",
                "refactor(core): update API",
                "-m",
                "Some details\n\nBREAKING CHANGE: renamed entrypoint",
            )

            plan = next_version.build_plan_from_repo(
                repo_dir=repo,
                event_name="workflow_dispatch",
                head_ref="HEAD",
                bump="auto",
                input_version="",
                pushed_tag="",
                is_dry_run=True,
                is_draft=False,
            )
            self.assertEqual(plan.previous_tag, "v1.0.0")
            self.assertEqual(plan.version, "2.0.0")
            self.assertEqual(plan.bump_applied, "major")
            self.assertTrue(plan.commits[0].is_breaking)

            head = self._git(repo, "rev-parse", "HEAD")
            self._git(repo, "tag", "-a", "v2.0.0", "-m", "Release v2.0.0")
            # Annotated tag object SHA differs from commit SHA, so lookup must peel to commit.
            self.assertEqual(next_version.lookup_tag_commit(repo, "v2.0.0"), head)


if __name__ == "__main__":
    unittest.main()
