#!/usr/bin/env python3
"""Opt-in installer for optional tutor-prep and tutor-sift global skills."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import sys
from typing import List, Optional, Sequence, Tuple

SKILL_NAMES: Tuple[str, ...] = ("tutor-prep", "tutor-sift")


@dataclass(frozen=True)
class TargetSpec:
    """One candidate agent skills directory under a user's home."""

    label: str
    detect_dir: Optional[Path]
    skills_dir: Path


def skills_root() -> Path:
    """Return the absolute path to learning/skills in this repository."""
    return (Path(__file__).resolve().parent / "skills").resolve()


def candidate_targets(home: Path) -> List[TargetSpec]:
    """Build the ordered list of candidate agent global skills folders."""
    return [
        TargetSpec("claude", home / ".claude", home / ".claude" / "skills"),
        TargetSpec("codex", home / ".codex", home / ".codex" / "skills"),
        TargetSpec("antigravity", home / ".gemini", home / ".gemini" / "config" / "skills"),
        TargetSpec("agents", None, home / ".agents" / "skills"),
    ]


def resolve_link_target(link_path: Path) -> Optional[Path]:
    """Resolve a symlink target relative to its parent; return None on loop or OS error."""
    try:
        raw_target = Path(os.readlink(link_path))
        if not raw_target.is_absolute():
            raw_target = link_path.parent / raw_target
        return raw_target.resolve(strict=False)
    except (OSError, RuntimeError):
        return None


def is_managed_symlink(link_path: Path, expected_source: Path) -> bool:
    """Return True only when link_path is a symlink pointing to expected_source."""
    if not link_path.is_symlink():
        return False
    resolved_target = resolve_link_target(link_path)
    if resolved_target is None:
        return False
    return resolved_target == expected_source.resolve(strict=False)


def blocking_non_directory(target_dir: Path, home: Path) -> Optional[Path]:
    """Return the first existing path between home and target_dir that is not a directory."""
    try:
        rel_parts = target_dir.relative_to(home).parts
    except ValueError:
        rel_parts = ()
    current = home
    for part in rel_parts:
        current = current / part
        if os.path.lexists(current) and not current.is_dir():
            return current
    return None


def classify_link_state(link_path: Path, expected_source: Path) -> str:
    """Inspect a skill slot without modifying the filesystem."""
    if link_path.is_symlink():
        if is_managed_symlink(link_path, expected_source):
            return "linked"
        return "conflict-symlink"
    if link_path.is_dir():
        return "conflict-dir"
    if os.path.lexists(link_path):
        return "conflict-file"
    return "not-installed"


def select_install_dirs(home: Path) -> Tuple[List[Path], List[str]]:
    """Choose detected agent skills dirs for install, deduplicated by real path."""
    selected: List[Path] = []
    seen_real: set[Path] = set()
    warnings: List[str] = []

    for spec in candidate_targets(home):
        if spec.detect_dir is not None and not spec.detect_dir.is_dir():
            continue
        blocker = blocking_non_directory(spec.skills_dir, home)
        if blocker is not None:
            warnings.append(f"skipped {spec.skills_dir}: {blocker} exists and is not a directory")
            continue
        real_dir = spec.skills_dir.resolve(strict=False)
        if real_dir in seen_real:
            continue
        seen_real.add(real_dir)
        selected.append(spec.skills_dir)
    return selected, warnings


def validate_sources(source_root: Path) -> List[str]:
    """Verify every bundled skill folder and SKILL.md exists before linking."""
    errors: List[str] = []
    for name in SKILL_NAMES:
        skill_dir = source_root / name
        if not skill_dir.is_dir() or not (skill_dir / "SKILL.md").is_file():
            errors.append(f"missing skill source: {skill_dir}/SKILL.md")
    return errors


def install_skills(home: Path, source_root: Path) -> Tuple[int, List[str]]:
    """Link tutor-prep and tutor-sift into detected agent skills directories."""
    source_errors = validate_sources(source_root)
    if source_errors:
        return 1, source_errors

    target_dirs, lines = select_install_dirs(home)
    had_conflict = bool(lines)

    for target_dir in target_dirs:
        target_dir.mkdir(parents=True, exist_ok=True)
        for name in SKILL_NAMES:
            source_dir = (source_root / name).resolve()
            link_path = target_dir / name
            state = classify_link_state(link_path, source_dir)

            if state == "linked":
                lines.append(f"ok {link_path} -> {source_dir}")
                continue
            if state == "not-installed":
                os.symlink(source_dir, link_path)
                lines.append(f"linked {link_path} -> {source_dir}")
                continue

            had_conflict = True
            if state == "conflict-symlink":
                other = os.readlink(link_path)
                lines.append(f"skipped {link_path}: symlink points elsewhere ({other})")
            else:
                lines.append(f"skipped {link_path}: non-managed path exists ({state})")

    return (1 if had_conflict else 0), lines


def uninstall_skills(home: Path, source_root: Path) -> Tuple[int, List[str]]:
    """Remove only symlinks pointing to this repository's learning/skills/."""
    lines: List[str] = []
    seen_real: set[Path] = set()

    for spec in candidate_targets(home):
        if not spec.skills_dir.is_dir():
            continue
        real_dir = spec.skills_dir.resolve(strict=False)
        if real_dir in seen_real:
            continue
        seen_real.add(real_dir)

        for name in SKILL_NAMES:
            source_dir = (source_root / name).resolve(strict=False)
            link_path = spec.skills_dir / name
            state = classify_link_state(link_path, source_dir)

            if state == "linked":
                link_path.unlink()
                lines.append(f"removed {link_path}")
            elif state != "not-installed":
                lines.append(f"kept {link_path}: not managed by this repo ({state})")

    if not lines:
        lines.append("nothing to remove")
    return 0, lines


def status_skills(home: Path, source_root: Path) -> Tuple[int, List[str]]:
    """Report installation status for all candidate agent skills directories."""
    lines: List[str] = []
    for spec in candidate_targets(home):
        if spec.detect_dir is not None and not spec.detect_dir.is_dir():
            continue
        if blocking_non_directory(spec.skills_dir, home) is not None:
            lines.append(f"{spec.label}: {spec.skills_dir} [invalid-dir]")
            continue
        for name in SKILL_NAMES:
            source_dir = (source_root / name).resolve(strict=False)
            link_path = spec.skills_dir / name
            state = classify_link_state(link_path, source_dir)
            lines.append(f"{spec.label}: {link_path} [{state}]")
    return 0, lines


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    """Parse CLI arguments for the opt-in skills installer."""
    parser = argparse.ArgumentParser(
        description="Opt-in installer for tutor-prep and tutor-sift global skills."
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--install",
        action="store_true",
        help="Link tutor-prep and tutor-sift into detected agent skills dirs (default).",
    )
    mode.add_argument(
        "--uninstall",
        action="store_true",
        help="Remove only symlinks pointing to this repo's learning/skills/.",
    )
    mode.add_argument(
        "--status",
        action="store_true",
        help="Show installation status without modifying any files.",
    )
    parser.add_argument(
        "--home",
        type=Path,
        default=None,
        help="Override the home directory (useful for isolated testing).",
    )
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    """Run the requested opt-in skill installation command."""
    args = parse_args(argv)
    home = args.home.expanduser().resolve() if args.home is not None else Path.home().resolve()
    if not home.is_dir():
        print(f"error: home path is not an existing directory: {home}", file=sys.stderr)
        return 1
    source_root = skills_root()

    if args.uninstall:
        code, lines = uninstall_skills(home, source_root)
    elif args.status:
        code, lines = status_skills(home, source_root)
    else:
        code, lines = install_skills(home, source_root)

    for line in lines:
        print(line)
    return code


if __name__ == "__main__":
    sys.exit(main())
