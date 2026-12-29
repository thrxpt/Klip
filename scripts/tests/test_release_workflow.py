import re
import unittest
from pathlib import Path

WORKFLOW_PATH = Path(__file__).resolve().parents[2] / ".github" / "workflows" / "release.yml"


def extract_job_block(yaml_text: str, job_name: str) -> str:
    match = re.search(rf"^  {re.escape(job_name)}:\s*$", yaml_text, flags=re.MULTILINE)
    if not match:
        raise AssertionError(f"Job '{job_name}' not found in {WORKFLOW_PATH}")
    rest = yaml_text[match.end() :]
    next_job = re.search(r"^  [A-Za-z0-9_-]+:\s*$", rest, flags=re.MULTILINE)
    return rest[: next_job.start()] if next_job else rest


def extract_step_block(job_block: str, step_name: str) -> str:
    match = re.search(
        rf"^      - name: {re.escape(step_name)}\s*$", job_block, flags=re.MULTILINE
    )
    if not match:
        raise AssertionError(f"Step '{step_name}' not found in publish job")
    rest = job_block[match.end() :]
    next_step = re.search(r"^      - name:", rest, flags=re.MULTILINE)
    return rest[: next_step.start()] if next_step else rest


def join_line_continuations(text: str) -> list[str]:
    joined: list[str] = []
    current = ""
    for line in text.splitlines():
        stripped_end = line.rstrip()
        if stripped_end.endswith("\\"):
            current += stripped_end[:-1] + " "
        else:
            current += line
            joined.append(current)
            current = ""
    if current:
        joined.append(current)
    return joined


class ReleaseWorkflowTests(unittest.TestCase):
    def test_publish_step_sets_gh_repo_env(self) -> None:
        workflow = WORKFLOW_PATH.read_text(encoding="utf-8")
        publish_job = extract_job_block(workflow, "publish")
        publish_step = extract_step_block(publish_job, "Publish GitHub Release")
        self.assertRegex(
            publish_step,
            re.compile(r"^\s+GH_REPO:\s*\$\{\{\s*github\.repository\s*\}\}\s*$", re.MULTILINE),
            "Publish GitHub Release step must set GH_REPO: ${{ github.repository }}",
        )

    def test_publish_job_gh_release_commands_pass_repo_flag(self) -> None:
        workflow = WORKFLOW_PATH.read_text(encoding="utf-8")
        publish_job = extract_job_block(workflow, "publish")
        invocations = [
            line.strip()
            for line in join_line_continuations(publish_job)
            if re.search(r"\bgh\s+release\s+[a-z]+\b", line)
        ]
        self.assertGreaterEqual(
            len(invocations),
            5,
            f"Expected at least 5 gh release invocations in publish job, found {len(invocations)}",
        )
        for cmd in invocations:
            with self.subTest(command=cmd):
                self.assertRegex(
                    cmd,
                    r"(?:^|\s)(?:--repo(?:\s+|=)|-R\s+)\S+",
                    f"gh release command missing --repo/-R flag: {cmd}",
                )


if __name__ == "__main__":
    unittest.main()
