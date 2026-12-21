"""Tests for opt-in tutor-prep/tutor-sift skills and install-skills.py."""

from __future__ import annotations

import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parents[2]
LEARNING_DIR = REPO_ROOT / "learning"
SKILLS_DIR = LEARNING_DIR / "skills"
INSTALLER_PATH = LEARNING_DIR / "install-skills.py"


def load_installer_module():
    """Load learning/install-skills.py as a module for direct unit testing."""
    spec = importlib.util.spec_from_file_location("learning_install_skills", INSTALLER_PATH)
    module = importlib.util.module_from_spec(spec)
    sys.modules["learning_install_skills"] = module
    spec.loader.exec_module(module)
    return module


def parse_frontmatter(text: str) -> dict[str, str]:
    """Parse simple key: value YAML frontmatter from a SKILL.md document."""
    lines = text.splitlines()
    if len(lines) < 3 or lines[0].strip() != "---":
        return {}
    fields: dict[str, str] = {}
    for line in lines[1:]:
        if line.strip() == "---":
            return fields
        if ":" in line:
            key, value = line.split(":", 1)
            fields[key.strip()] = value.strip()
    return {}


class SkillDocumentTests(unittest.TestCase):
    def test_tutor_prep_skill_frontmatter_structure_and_safety(self):
        path = SKILLS_DIR / "tutor-prep" / "SKILL.md"
        self.assertTrue(path.is_file(), f"missing {path}")
        text = path.read_text(encoding="utf-8")
        self.assertLess(len(text), 8000)

        fm = parse_frontmatter(text)
        self.assertEqual(fm.get("name"), "tutor-prep")
        self.assertTrue(len(fm.get("description", "")) > 20)

        for required in (
            "pair-build",
            "learn-repo",
            "study_docs/00-brief.agentk.md",
            ".git/info/exclude",
            "# Learning Brief",
            "## Mode & Goal",
            "## Prior Knowledge & Skip List",
            "## Stages / Milestones",
            "## Key Concepts & Pitfalls",
            "## Local Files to Inspect",
            "## Reference URLs",
            ":load-brief",
            "registry.json",
            "AGENT_KIT_LEARNING_DIR",
            ".gitignore",
        ):
            self.assertIn(required, text)
        self.assertIn("NEVER", text)

    def test_tutor_sift_skill_frontmatter_structure_and_safety(self):
        path = SKILLS_DIR / "tutor-sift" / "SKILL.md"
        self.assertTrue(path.is_file(), f"missing {path}")
        text = path.read_text(encoding="utf-8")
        self.assertLess(len(text), 8000)

        fm = parse_frontmatter(text)
        self.assertEqual(fm.get("name"), "tutor-sift")
        self.assertTrue(len(fm.get("description", "")) > 20)

        for required in (
            "study_docs/*.agentk.md",
            "00-brief.agentk.md",
            "active voice",
            "25 words",
            "registry.json",
            "AGENT_KIT_LEARNING_DIR",
            ".gitignore",
        ):
            self.assertIn(required, text)
        self.assertIn("NEVER", text)


class OptInInstallerTests(unittest.TestCase):
    def run_cli(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, "-B", str(INSTALLER_PATH), *args],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_install_idempotent_status_and_uninstall_in_fresh_home(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            # Status before install does not create directories.
            status_before = self.run_cli("--status", "--home", str(home))
            self.assertEqual(status_before.returncode, 0)
            self.assertIn("[not-installed]", status_before.stdout)
            self.assertFalse((home / ".agents").exists())

            # Default action is --install.
            first = self.run_cli("--home", str(home))
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            for name in ("tutor-prep", "tutor-sift"):
                link = home / ".agents" / "skills" / name
                self.assertTrue(link.is_symlink())
                self.assertEqual(link.resolve(), (SKILLS_DIR / name).resolve())

            # Re-install is idempotent.
            second = self.run_cli("--install", "--home", str(home))
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertIn("ok ", second.stdout)

            # Status reports linked.
            status_after = self.run_cli("--status", "--home", str(home))
            self.assertEqual(status_after.returncode, 0)
            self.assertIn("[linked]", status_after.stdout)

            # Keep unrelated user file intact during uninstall.
            unrelated = home / ".agents" / "skills" / "my-custom-skill"
            unrelated.mkdir()
            (unrelated / "SKILL.md").write_text("custom\n", encoding="utf-8")

            removed = self.run_cli("--uninstall", "--home", str(home))
            self.assertEqual(removed.returncode, 0, removed.stdout + removed.stderr)
            for name in ("tutor-prep", "tutor-sift"):
                self.assertFalse(os.path.lexists(home / ".agents" / "skills" / name))
            self.assertTrue((unrelated / "SKILL.md").is_file())

            # Second uninstall is a clean no-op.
            removed_again = self.run_cli("--uninstall", "--home", str(home))
            self.assertEqual(removed_again.returncode, 0)
            self.assertIn("nothing to remove", removed_again.stdout)

    def test_installs_into_all_detected_agent_dirs(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            (home / ".claude").mkdir()
            (home / ".codex").mkdir()
            (home / ".gemini" / "config").mkdir(parents=True)

            result = self.run_cli("--install", "--home", str(home))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

            expected_dirs = [
                home / ".claude" / "skills",
                home / ".codex" / "skills",
                home / ".gemini" / "config" / "skills",
                home / ".agents" / "skills",
            ]
            for folder in expected_dirs:
                for name in ("tutor-prep", "tutor-sift"):
                    link = folder / name
                    self.assertTrue(link.is_symlink(), f"missing symlink {link}")
                    self.assertEqual(link.resolve(), (SKILLS_DIR / name).resolve())

            uninstall = self.run_cli("--uninstall", "--home", str(home))
            self.assertEqual(uninstall.returncode, 0)
            for folder in expected_dirs:
                for name in ("tutor-prep", "tutor-sift"):
                    self.assertFalse(os.path.lexists(folder / name))

    def test_refuses_to_clobber_preexisting_real_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            user_dir = home / ".agents" / "skills" / "tutor-prep"
            user_dir.mkdir(parents=True)
            sentinel = user_dir / "SKILL.md"
            sentinel.write_text("user-owned content\n", encoding="utf-8")

            install = self.run_cli("--install", "--home", str(home))
            self.assertEqual(install.returncode, 1)
            self.assertIn("conflict-dir", install.stdout)
            self.assertFalse(user_dir.is_symlink())
            self.assertEqual(sentinel.read_text(encoding="utf-8"), "user-owned content\n")
            # Non-conflicting skill still links cleanly.
            self.assertTrue((home / ".agents" / "skills" / "tutor-sift").is_symlink())

            uninstall = self.run_cli("--uninstall", "--home", str(home))
            self.assertEqual(uninstall.returncode, 0)
            self.assertTrue(sentinel.is_file())
            self.assertEqual(sentinel.read_text(encoding="utf-8"), "user-owned content\n")
            self.assertFalse(os.path.lexists(home / ".agents" / "skills" / "tutor-sift"))

    def test_refuses_to_clobber_foreign_or_broken_symlinks(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            skills_home = home / ".agents" / "skills"
            skills_home.mkdir(parents=True)

            foreign_target = home / "other-repo" / "tutor-prep"
            foreign_target.mkdir(parents=True)
            foreign_link = skills_home / "tutor-prep"
            os.symlink(foreign_target, foreign_link)

            broken_target = home / "does-not-exist" / "tutor-sift"
            broken_link = skills_home / "tutor-sift"
            os.symlink(broken_target, broken_link)

            install = self.run_cli("--install", "--home", str(home))
            self.assertEqual(install.returncode, 1)
            self.assertIn("symlink points elsewhere", install.stdout)
            self.assertEqual(Path(os.readlink(foreign_link)), foreign_target)
            self.assertEqual(Path(os.readlink(broken_link)), broken_target)

            uninstall = self.run_cli("--uninstall", "--home", str(home))
            self.assertEqual(uninstall.returncode, 0)
            self.assertTrue(foreign_link.is_symlink())
            self.assertTrue(broken_link.is_symlink())
            self.assertEqual(Path(os.readlink(foreign_link)), foreign_target)
            self.assertEqual(Path(os.readlink(broken_link)), broken_target)

    def test_handles_non_directory_skills_path_and_deduplicates_linked_dirs(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            (home / ".claude").mkdir()
            (home / ".claude" / "skills").write_text("not a dir\n", encoding="utf-8")

            # Link ~/.codex/skills -> ~/.agents/skills to verify deduplication.
            (home / ".agents" / "skills").mkdir(parents=True)
            (home / ".codex").mkdir()
            os.symlink(home / ".agents" / "skills", home / ".codex" / "skills")

            install = self.run_cli("--install", "--home", str(home))
            self.assertEqual(install.returncode, 1)
            self.assertIn("is not a directory", install.stdout)
            self.assertTrue((home / ".agents" / "skills" / "tutor-prep").is_symlink())
            self.assertEqual(
                (home / ".claude" / "skills").read_text(encoding="utf-8"),
                "not a dir\n",
            )

    def test_interrogate_regressions_symlink_loop_blocking_ancestor_and_invalid_home(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            skills_home = home / ".agents" / "skills"
            skills_home.mkdir(parents=True)
            # Self-referential symlink loop must never crash and must be preserved.
            loop_link = skills_home / "tutor-prep"
            os.symlink("tutor-prep", loop_link)

            # Non-directory ancestor (~/.gemini/config is a file) must not crash mkdir.
            (home / ".gemini").mkdir()
            (home / ".gemini" / "config").write_text("file\n", encoding="utf-8")

            status = self.run_cli("--status", "--home", str(home))
            self.assertEqual(status.returncode, 0, status.stderr)
            self.assertIn("[conflict-symlink]", status.stdout)
            self.assertIn("[invalid-dir]", status.stdout)

            install = self.run_cli("--install", "--home", str(home))
            self.assertEqual(install.returncode, 1, install.stderr)
            self.assertEqual(os.readlink(loop_link), "tutor-prep")
            self.assertTrue((skills_home / "tutor-sift").is_symlink())

            uninstall = self.run_cli("--uninstall", "--home", str(home))
            self.assertEqual(uninstall.returncode, 0, uninstall.stderr)
            self.assertTrue(loop_link.is_symlink())
            self.assertEqual(os.readlink(loop_link), "tutor-prep")

            # Non-directory --home must fail cleanly with exit code 1.
            not_a_home = home / "regular-file"
            not_a_home.write_text("hi\n", encoding="utf-8")
            bad_home = self.run_cli("--install", "--home", str(not_a_home))
            self.assertEqual(bad_home.returncode, 1)
            self.assertIn("not an existing directory", bad_home.stderr)


class IsolationD003Tests(unittest.TestCase):
    def test_normal_kit_installers_and_templates_do_not_reference_tutor_skills(self):
        forbidden = ("tutor-prep", "tutor-sift", "install-skills.py")
        paths_to_check = [
            REPO_ROOT / "install.sh",
            REPO_ROOT / "install-global.sh",
        ]
        for folder in (REPO_ROOT / "templates", REPO_ROOT / "global-skills"):
            if folder.is_dir():
                for item in folder.rglob("*"):
                    if item.is_file():
                        paths_to_check.append(item)

        for path in paths_to_check:
            text = path.read_text(encoding="utf-8", errors="ignore")
            for token in forbidden:
                self.assertNotIn(
                    token,
                    text,
                    f"D-003 isolation violation: {path} references {token}",
                )


if __name__ == "__main__":
    unittest.main()
