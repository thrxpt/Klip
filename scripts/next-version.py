#!/usr/bin/env python3
"""Recommend and validate the next Klip release version from git history."""

from __future__ import annotations

import argparse
import dataclasses
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Iterable, Sequence

VERSION_RE = re.compile(r"^v?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?$")
COMMIT_HEADER_RE = re.compile(r"^(?P<type>[a-zA-Z]+)(?:\((?P<scope>[^)]+)\))?(?P<bang>!)?:\s*(?P<desc>.+)$")
BREAKING_FOOTER_RE = re.compile(r"^BREAKING[ -]CHANGE:\s*\S+", re.MULTILINE)
VALID_BUMPS = ("auto", "patch", "minor", "major")

CATEGORY_ORDER = (
    "breaking",
    "feat",
    "fix",
    "perf",
    "refactor",
    "docs",
    "chore",
    "build",
    "ci",
    "test",
    "style",
    "revert",
    "other",
)

CATEGORY_LABELS = {
    "breaking": "Breaking Changes",
    "feat": "Features",
    "fix": "Fixes",
    "perf": "Performance",
    "refactor": "Refactors",
    "docs": "Docs",
    "chore": "Chores",
    "build": "Build",
    "ci": "CI",
    "test": "Tests",
    "style": "Style",
    "revert": "Reverts",
    "other": "Other",
}

KNOWN_TYPES = set(CATEGORY_ORDER) - {"breaking", "other"}


class ReleasePlanError(ValueError):
    """Raised when release inputs or repository state cannot produce a safe plan."""


@dataclasses.dataclass(frozen=True)
class SemVer:
    major: int
    minor: int
    patch: int
    prerelease: str | None = None

    @property
    def is_prerelease(self) -> bool:
        return self.prerelease is not None

    @property
    def sort_key(self) -> tuple[int, int, int, int, tuple[tuple[int, int | str], ...]]:
        if self.prerelease is None:
            return (self.major, self.minor, self.patch, 1, ())
        parts: list[tuple[int, int | str]] = []
        for token in self.prerelease.split("."):
            if token.isdigit():
                parts.append((0, int(token)))
            else:
                parts.append((1, token))
        return (self.major, self.minor, self.patch, 0, tuple(parts))

    def bump(self, kind: str) -> "SemVer":
        if kind == "major":
            return SemVer(self.major + 1, 0, 0)
        if kind == "minor":
            return SemVer(self.major, self.minor + 1, 0)
        if kind == "patch":
            return SemVer(self.major, self.minor, self.patch + 1)
        raise ReleasePlanError(f"Unsupported bump kind: {kind}")

    def format(self) -> str:
        core = f"{self.major}.{self.minor}.{self.patch}"
        if self.prerelease is not None:
            return f"{core}-{self.prerelease}"
        return core


@dataclasses.dataclass(frozen=True)
class CommitInfo:
    sha: str
    full_sha: str
    subject: str
    body: str
    category: str
    is_breaking: bool


@dataclasses.dataclass(frozen=True)
class ReleasePlan:
    event_name: str
    head_sha: str
    previous_tag: str | None
    previous_version: str | None
    version: str
    tag: str
    bump_selected: str
    bump_applied: str
    bump_reason: str
    recommended_bump: str | None
    is_prerelease: bool
    is_draft: bool
    is_dry_run: bool
    should_release: bool
    publish_channels: bool
    candidates: dict[str, str]
    commits: tuple[CommitInfo, ...]
    warnings: tuple[str, ...]

    def to_dict(self) -> dict[str, object]:
        return {
            "event_name": self.event_name,
            "head_sha": self.head_sha,
            "previous_tag": self.previous_tag,
            "previous_version": self.previous_version,
            "version": self.version,
            "tag": self.tag,
            "bump_selected": self.bump_selected,
            "bump_applied": self.bump_applied,
            "bump_reason": self.bump_reason,
            "recommended_bump": self.recommended_bump,
            "is_prerelease": self.is_prerelease,
            "is_draft": self.is_draft,
            "is_dry_run": self.is_dry_run,
            "should_release": self.should_release,
            "publish_channels": self.publish_channels,
            "candidates": self.candidates,
            "commits": [
                {
                    "sha": c.sha,
                    "subject": c.subject,
                    "category": c.category,
                    "is_breaking": c.is_breaking,
                }
                for c in self.commits
            ],
            "warnings": list(self.warnings),
        }


def parse_semver(raw: str) -> tuple[SemVer, str]:
    cleaned = raw.strip()
    match = VERSION_RE.match(cleaned)
    if not match:
        raise ReleasePlanError(
            f"Invalid version '{raw}' (expected semver like 1.2.3 or 1.2.3-beta.1)"
        )
    major = int(match.group(1))
    minor = int(match.group(2))
    patch_raw = match.group(3)
    patch = int(patch_raw) if patch_raw is not None else 0
    prerelease = match.group(4)
    normalized = cleaned[1:] if cleaned.startswith("v") else cleaned
    return SemVer(major, minor, patch, prerelease), normalized


def classify_commit(sha: str, full_sha: str, subject: str, body: str) -> CommitInfo:
    header = COMMIT_HEADER_RE.match(subject.strip())
    is_breaking = bool(BREAKING_FOOTER_RE.search(body))
    commit_type = "other"
    if header:
        raw_type = header.group("type").lower()
        commit_type = raw_type if raw_type in KNOWN_TYPES else "other"
        if header.group("bang"):
            is_breaking = True
    category = "breaking" if is_breaking else commit_type
    return CommitInfo(
        sha=sha,
        full_sha=full_sha,
        subject=subject.strip(),
        body=body,
        category=category,
        is_breaking=is_breaking,
    )


def _plural(count: int, singular: str, plural: str | None = None) -> str:
    word = singular if count == 1 else (plural or f"{singular}s")
    return f"{count} {word}"


def recommend_bump(previous: SemVer, commits: Sequence[CommitInfo]) -> tuple[str, str]:
    if not commits:
        return "patch", "no new commits since previous tag"

    breaking_count = sum(1 for c in commits if c.is_breaking)
    feat_count = sum(1 for c in commits if c.category == "feat")
    fix_count = sum(1 for c in commits if c.category == "fix")
    perf_count = sum(1 for c in commits if c.category == "perf")

    if breaking_count > 0:
        if previous.major >= 1:
            return "major", f"{_plural(breaking_count, 'breaking change')}"
        return (
            "minor",
            f"{_plural(breaking_count, 'breaking change')} on 0.x version",
        )
    if feat_count > 0:
        return "minor", f"{_plural(feat_count, 'feat commit')}"
    if fix_count > 0 or perf_count > 0:
        parts: list[str] = []
        if fix_count > 0:
            parts.append(_plural(fix_count, "fix commit"))
        if perf_count > 0:
            parts.append(_plural(perf_count, "perf commit"))
        return "patch", ", ".join(parts)
    return (
        "patch",
        f"no feat/fix commits; defaulting to patch for {_plural(len(commits), 'commit')}",
    )


def select_previous_stable_tag(
    tags: Iterable[str],
    exclude_tag: str | None = None,
) -> tuple[str, SemVer] | None:
    best: tuple[SemVer, str] | None = None
    for tag in tags:
        if exclude_tag and tag == exclude_tag:
            continue
        try:
            parsed, _ = parse_semver(tag)
        except ReleasePlanError:
            continue
        if parsed.is_prerelease:
            continue
        if best is None or parsed.sort_key > best[0].sort_key:
            best = (parsed, tag)
    if best is None:
        return None
    return best[1], best[0]


def resolve_plan(
    *,
    event_name: str,
    head_sha: str,
    merged_tags: Iterable[str],
    commits_loader,
    tag_commit_lookup,
    bump: str = "auto",
    input_version: str = "",
    pushed_tag: str = "",
    is_dry_run: bool = False,
    is_draft: bool = False,
) -> ReleasePlan:
    if bump not in VALID_BUMPS:
        raise ReleasePlanError(
            f"Invalid bump '{bump}' (expected one of: {', '.join(VALID_BUMPS)})"
        )

    explicit_version = input_version.strip()
    exclude_tag: str | None = None
    if event_name == "push":
        exclude_tag = pushed_tag.strip() or None
    elif explicit_version:
        exclude_tag = f"v{explicit_version.lstrip('v')}"

    previous = select_previous_stable_tag(merged_tags, exclude_tag=exclude_tag)
    previous_tag = previous[0] if previous else None
    previous_semver = previous[1] if previous else None
    commits = tuple(commits_loader(previous_tag))

    candidates: dict[str, str] = {}
    recommended_bump: str | None = None
    recommended_reason = ""
    if previous_semver is not None:
        candidates = {
            kind: previous_semver.bump(kind).format()
            for kind in ("patch", "minor", "major")
        }
        recommended_bump, recommended_reason = recommend_bump(previous_semver, commits)

    warnings: list[str] = []
    if previous_tag is not None and not commits:
        if (
            event_name == "workflow_dispatch"
            and not explicit_version
            and bump == "auto"
            and not is_dry_run
        ):
            raise ReleasePlanError(
                f"No new commits since {previous_tag}; nothing to release. "
                "Provide an explicit version or bump to re-release."
            )
        warnings.append(f"No new commits since {previous_tag}.")

    if event_name == "push":
        raw_tag = pushed_tag.strip()
        if not raw_tag:
            raise ReleasePlanError("Push event is missing tag name.")
        parsed, normalized = parse_semver(raw_tag)
        tag = raw_tag if raw_tag.startswith("v") else f"v{normalized}"
        bump_selected = "tag"
        bump_applied = "tag"
        bump_reason = f"triggered by tag push {tag}"
    elif explicit_version:
        parsed, normalized = parse_semver(explicit_version)
        tag = f"v{normalized}"
        bump_selected = "explicit"
        bump_applied = "explicit"
        bump_reason = f"manual version override ({tag})"
    elif previous_semver is None:
        parsed = SemVer(0, 1, 0)
        normalized = parsed.format()
        tag = f"v{normalized}"
        bump_selected = bump
        bump_applied = "initial"
        bump_reason = "no prior stable tag found; starting at 0.1.0"
    elif bump == "auto":
        applied = recommended_bump or "patch"
        parsed = previous_semver.bump(applied)
        normalized = parsed.format()
        tag = f"v{normalized}"
        bump_selected = "auto"
        bump_applied = applied
        bump_reason = recommended_reason
    else:
        parsed = previous_semver.bump(bump)
        normalized = parsed.format()
        tag = f"v{normalized}"
        bump_selected = bump
        bump_applied = bump
        if recommended_bump and recommended_bump != bump:
            bump_reason = (
                f"manual {bump} bump (auto recommended {recommended_bump}: {recommended_reason})"
            )
        else:
            bump_reason = f"manual {bump} bump"

    if event_name != "push":
        existing_sha = tag_commit_lookup(tag)
        if existing_sha is not None:
            if existing_sha != head_sha:
                message = (
                    f"Tag {tag} already exists at {existing_sha[:7]} "
                    f"(current HEAD is {head_sha[:7]})."
                )
                if is_dry_run or event_name == "local":
                    warnings.append(message)
                else:
                    raise ReleasePlanError(
                        f"{message} Choose a newer version or run from that tagged commit."
                    )
            else:
                warnings.append(
                    f"Tag {tag} already points to HEAD ({head_sha[:7]}); release will update it idempotently."
                )

    is_prerelease = parsed.is_prerelease
    should_release = not is_dry_run
    publish_channels = should_release and not is_prerelease and not is_draft

    return ReleasePlan(
        event_name=event_name,
        head_sha=head_sha,
        previous_tag=previous_tag,
        previous_version=previous_semver.format() if previous_semver else None,
        version=normalized,
        tag=tag,
        bump_selected=bump_selected,
        bump_applied=bump_applied,
        bump_reason=bump_reason,
        recommended_bump=recommended_bump,
        is_prerelease=is_prerelease,
        is_draft=is_draft,
        is_dry_run=is_dry_run,
        should_release=should_release,
        publish_channels=publish_channels,
        candidates=candidates,
        commits=commits,
        warnings=tuple(warnings),
    )


def _run_git(repo_dir: Path, args: Sequence[str], check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(repo_dir), *args],
        text=True,
        capture_output=True,
        check=check,
    )


def load_git_commits(repo_dir: Path, previous_tag: str | None, head_ref: str) -> list[CommitInfo]:
    rev_range = f"{previous_tag}..{head_ref}" if previous_tag else head_ref
    # ASCII record/unit separators keep multi-line commit bodies unambiguous.
    result = _run_git(repo_dir, ["log", "--format=%H%x1f%h%x1f%s%x1f%b%x1e", rev_range])
    commits: list[CommitInfo] = []
    for record in result.stdout.split("\x1e"):
        record = record.strip("\n")
        if not record:
            continue
        fields = record.split("\x1f", 3)
        if len(fields) < 3:
            continue
        full_sha = fields[0].strip()
        short_sha = fields[1].strip()
        subject = fields[2].strip()
        body = fields[3] if len(fields) > 3 else ""
        commits.append(classify_commit(short_sha, full_sha, subject, body))
    return commits


def lookup_tag_commit(repo_dir: Path, tag: str) -> str | None:
    result = _run_git(
        repo_dir,
        ["rev-parse", "--verify", "--quiet", f"refs/tags/{tag}^{{commit}}"],
        check=False,
    )
    if result.returncode != 0:
        return None
    sha = result.stdout.strip()
    return sha or None


def build_plan_from_repo(
    *,
    repo_dir: Path,
    event_name: str,
    head_ref: str,
    bump: str,
    input_version: str,
    pushed_tag: str,
    is_dry_run: bool,
    is_draft: bool,
) -> ReleasePlan:
    head_sha = _run_git(repo_dir, ["rev-parse", head_ref]).stdout.strip()
    tags_raw = _run_git(repo_dir, ["tag", "--merged", head_sha, "--list", "v*"]).stdout
    merged_tags = [line.strip() for line in tags_raw.splitlines() if line.strip()]
    return resolve_plan(
        event_name=event_name,
        head_sha=head_sha,
        merged_tags=merged_tags,
        commits_loader=lambda prev_tag: load_git_commits(repo_dir, prev_tag, head_sha),
        tag_commit_lookup=lambda tag: lookup_tag_commit(repo_dir, tag),
        bump=bump,
        input_version=input_version,
        pushed_tag=pushed_tag,
        is_dry_run=is_dry_run,
        is_draft=is_draft,
    )


def _group_commits(commits: Sequence[CommitInfo]) -> list[tuple[str, list[CommitInfo]]]:
    grouped: dict[str, list[CommitInfo]] = {}
    for commit in commits:
        grouped.setdefault(commit.category, []).append(commit)
    return [(cat, grouped[cat]) for cat in CATEGORY_ORDER if cat in grouped]


def format_text(plan: ReleasePlan) -> str:
    lines = [
        f"Latest tag:   {plan.previous_tag or '(none)'}",
        f"Commits:      {len(plan.commits)}"
        + (f" (since {plan.previous_tag})" if plan.previous_tag else ""),
        f"Next version: {plan.tag} ({plan.bump_applied}: {plan.bump_reason})",
    ]
    if plan.candidates:
        cand = "  ".join(f"{k}={plan.candidates[k]}" for k in ("patch", "minor", "major"))
        lines.append(f"Candidates:   {cand}")
    if plan.is_prerelease:
        lines.append("Channel:      prerelease (skips Sparkle appcast and Homebrew tap)")
    elif plan.is_draft:
        lines.append("Channel:      draft (skips Sparkle appcast and Homebrew tap)")
    for warning in plan.warnings:
        lines.append(f"Warning:      {warning}")
    if plan.commits:
        lines.append("")
        lines.append("Included commits:")
        for category, items in _group_commits(plan.commits):
            lines.append(f"  {CATEGORY_LABELS[category]} ({len(items)}):")
            for item in items:
                lines.append(f"    - {item.sha} {item.subject}")
    return "\n".join(lines) + "\n"


def _sanitize_output_value(value: str) -> str:
    return value.replace("\r", " ").replace("\n", " ").strip()


def format_github_output(plan: ReleasePlan) -> str:
    pairs = [
        ("version", plan.version),
        ("tag", plan.tag),
        ("previous_tag", plan.previous_tag or ""),
        ("bump_selected", plan.bump_selected),
        ("bump_applied", plan.bump_applied),
        ("bump_reason", plan.bump_reason),
        ("recommended_bump", plan.recommended_bump or ""),
        ("is_prerelease", "true" if plan.is_prerelease else "false"),
        ("is_draft", "true" if plan.is_draft else "false"),
        ("is_dry_run", "true" if plan.is_dry_run else "false"),
        ("should_release", "true" if plan.should_release else "false"),
        ("publish_channels", "true" if plan.publish_channels else "false"),
        ("commit_count", str(len(plan.commits))),
    ]
    return "\n".join(f"{k}={_sanitize_output_value(v)}" for k, v in pairs) + "\n"


def format_summary_markdown(plan: ReleasePlan, notes_preview: str = "") -> str:
    if plan.is_dry_run:
        heading = f"## Release Dry Run: {plan.tag}"
        mode = "Dry run (build and publish skipped)"
    elif plan.is_draft:
        heading = f"## Release Plan: {plan.tag} (draft)"
        mode = "Draft release (Sparkle appcast and Homebrew tap skipped)"
    elif plan.is_prerelease:
        heading = f"## Release Plan: {plan.tag} (prerelease)"
        mode = "Pre-release (Sparkle appcast and Homebrew tap skipped)"
    else:
        heading = f"## Release Plan: {plan.tag}"
        mode = "Full release (GitHub Release + Sparkle appcast + Homebrew tap)"

    lines = [
        heading,
        "",
        "| Field | Value |",
        "| --- | --- |",
        f"| Mode | {mode} |",
        f"| Previous tag | `{plan.previous_tag or '(none)'}` |",
        f"| Target version | `{plan.tag}` |",
        f"| Bump | `{plan.bump_applied}` ({plan.bump_reason}) |",
        f"| Commits included | {len(plan.commits)} |",
        f"| Commit SHA | `{plan.head_sha[:7]}` |",
    ]
    if plan.candidates:
        cand_text = " / ".join(
            f"{k}: `{plan.candidates[k]}`" for k in ("patch", "minor", "major")
        )
        lines.append(f"| Bump options | {cand_text} |")

    if plan.warnings:
        lines.append("")
        for warning in plan.warnings:
            lines.append(f"> [!WARNING]\n> {warning}")

    if plan.commits:
        lines.append("")
        lines.append("### Commits")
        for category, items in _group_commits(plan.commits):
            lines.append(f"**{CATEGORY_LABELS[category]} ({len(items)})**")
            for item in items:
                lines.append(f"- `{item.sha}` {item.subject}")

    if notes_preview.strip():
        lines.extend(
            [
                "",
                "<details>",
                "<summary>Preview generated release notes</summary>",
                "",
                notes_preview.strip(),
                "",
                "</details>",
            ]
        )
    return "\n".join(lines) + "\n"


def parse_bool_flag(raw: str) -> bool:
    lowered = raw.strip().lower()
    if lowered in ("1", "true", "yes", "on"):
        return True
    if lowered in ("0", "false", "no", "off", ""):
        return False
    raise argparse.ArgumentTypeError(f"Expected boolean value, got '{raw}'")


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=".", help="Git repository path (default: .)")
    parser.add_argument("--head", default="HEAD", help="Target commit/ref (default: HEAD)")
    parser.add_argument(
        "--event-name",
        choices=("local", "workflow_dispatch", "push"),
        default="local",
        help="Release trigger context",
    )
    parser.add_argument(
        "--bump",
        choices=VALID_BUMPS,
        default="auto",
        help="Version bump strategy (default: auto)",
    )
    parser.add_argument("--version", default="", help="Explicit version override (e.g. 1.3.0)")
    parser.add_argument("--tag", default="", help="Pushed tag name when --event-name=push")
    parser.add_argument("--dry-run", type=parse_bool_flag, nargs="?", const=True, default=False)
    parser.add_argument("--draft", type=parse_bool_flag, nargs="?", const=True, default=False)
    parser.add_argument(
        "--format",
        choices=("text", "json", "github-output"),
        default="text",
        help="Output format printed to stdout",
    )
    parser.add_argument("--github-output", default="", help="Write github-output lines to file")
    parser.add_argument(
        "--github-step-summary",
        default="",
        help="Append Markdown summary to file",
    )
    parser.add_argument(
        "--notes-file",
        default="",
        help="Optional generated release notes Markdown to embed in summary",
    )

    args = parser.parse_args(argv)
    try:
        plan = build_plan_from_repo(
            repo_dir=Path(args.repo),
            event_name=args.event_name,
            head_ref=args.head,
            bump=args.bump,
            input_version=args.version,
            pushed_tag=args.tag,
            is_dry_run=bool(args.dry_run),
            is_draft=bool(args.draft),
        )
    except ReleasePlanError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    except subprocess.CalledProcessError as exc:
        stderr = (exc.stderr or "").strip()
        print(f"Error: git command failed: {stderr or exc}", file=sys.stderr)
        return 1

    if args.format == "json":
        sys.stdout.write(json.dumps(plan.to_dict(), indent=2) + "\n")
    elif args.format == "github-output":
        sys.stdout.write(format_github_output(plan))
    else:
        sys.stdout.write(format_text(plan))

    if args.github_output:
        with open(args.github_output, "a", encoding="utf-8") as fh:
            fh.write(format_github_output(plan))

    if args.github_step_summary:
        notes_preview = ""
        if args.notes_file and os.path.isfile(args.notes_file):
            with open(args.notes_file, "r", encoding="utf-8") as fh:
                notes_preview = fh.read()
        with open(args.github_step_summary, "a", encoding="utf-8") as fh:
            fh.write(format_summary_markdown(plan, notes_preview=notes_preview))

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
