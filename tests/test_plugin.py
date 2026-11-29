import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


PLUGIN = Path(__file__).resolve().parents[1]
MISE = shutil.which("mise")
URL = "https://github.com/example/herdr-sidebar.git"
PACKAGE = "herdr:example/herdr-sidebar"


class HerdrPluginTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="mise-herdr-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.home = self.root / "home"
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.repo = self.home / ".config/herdr-app/mods/sidebar"
        self.seed = self.root / "seed"
        self.remote = self.root / "remote.git"
        self.config = self.home / ".config/mise"
        self.config.mkdir(parents=True)
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith(("MISE_", "GIT_", "XDG_", "HERDR_"))}
        self.env.update({
            "HOME": str(self.home),
            "PATH": f"{self.bin}:{Path(MISE).parent}:/usr/bin:/bin",
            "MISE_CONFIG_DIR": str(self.config),
            "MISE_GLOBAL_CONFIG_FILE": str(self.config / "config.toml"),
            "MISE_DATA_DIR": str(self.root / "data/mise"),
            "MISE_STATE_DIR": str(self.root / "state/mise"),
            "MISE_CACHE_DIR": str(self.root / "cache/mise"),
            "MISE_HERDR_REMOTE_TTL": "0",
            "XDG_CACHE_HOME": str(self.root / "cache"),
            "GIT_CONFIG_GLOBAL": str(self.home / ".gitconfig"),
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_TERMINAL_PROMPT": "0",
        })
        (self.home / ".gitconfig").write_text(
            "[user]\nname = Fixture\nemail = fixture@example.invalid\n"
            "[commit]\ngpgsign = false\n[core]\nhooksPath = /dev/null\n"
            f'[url "{self.remote.as_uri()}"]\ninsteadOf = {URL}\n')
        self.declare(PACKAGE)
        self.check = self.home / ".local/bin/herdr-app"
        self.executable(self.check, '#!/bin/sh\ncase "$1" in --version) echo "herdr-app 1.2.3" ;;\n'
                                    'check) ! grep -q broken "$2/main.js" ;; esac\n')
        self.executable(self.home / ".local/bin/hc", "#!/bin/sh\nexit 0\n")
        self.run_command(MISE, "plugins", "link", "herdr", str(PLUGIN))
        self.git("init", "--bare", "--initial-branch=main", str(self.remote))
        self.git("init", "--initial-branch=main", str(self.seed))
        (self.seed / ".gitignore").write_text("*.d.ts\njsconfig.json\n")
        (self.seed / "main.js").write_text("initial\n")
        self.commit(self.seed, "initial")
        self.git("-C", str(self.seed), "remote", "add", "origin", self.remote.as_uri())
        self.git("-C", str(self.seed), "push", "-u", "origin", "main")
        self.repo.parent.mkdir(parents=True)
        self.git("clone", URL, str(self.repo))

    def declare(self, *packages):
        lines = "".join(f'"{package}" = "latest"\n' for package in packages)
        (self.config / "config.toml").write_text(f"[bootstrap.packages]\n{lines}")

    def run_command(self, *args, check=True):
        result = subprocess.run(args, cwd=self.home, env=self.env, text=True, capture_output=True)
        if check and result.returncode:
            self.fail(f"{args} failed:\n{result.stdout}\n{result.stderr}")
        return result

    def git(self, *args):
        return self.run_command("git", *args).stdout.strip()

    def head(self):
        return self.git("-C", str(self.repo), "rev-parse", "HEAD")

    def commit(self, repo, message):
        self.git("-C", str(repo), "add", ".")
        self.git("-C", str(repo), "commit", "-m", message)

    def executable(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        path.chmod(0o755)

    def apply(self, *args):
        result = self.run_command(MISE, "bootstrap", "packages", "apply", *args)
        return result.stdout + result.stderr

    def status(self):
        return self.run_command(MISE, "bootstrap", "packages", "status").stdout

    def push_change(self, text="remote update\n"):
        (self.seed / "main.js").write_text(text)
        self.commit(self.seed, "remote update")
        self.git("-C", str(self.seed), "push", "origin", "main")
        return self.git("-C", str(self.seed), "rev-parse", "HEAD")

    def assert_skipped(self, reason, before):
        self.assertIn("missing", self.status())
        output = self.apply()
        self.assertIn(reason, output)
        self.assertEqual(self.head(), before)

    def test_outdated_mod_is_missing_then_fast_forwarded_and_current(self):
        self.assertRegex(self.status(), r"herdr-sidebar\s+\w{7}\s+installed")
        expected = self.push_change()
        self.assertIn("missing", self.status())
        self.assertIn("would update", self.apply("--dry-run"))
        self.assertIn("updated to", self.apply())
        self.assertEqual(self.head(), expected)
        self.assertIn("installed", self.status())
        reflog = self.git("-C", str(self.repo), "reflog")
        self.apply()
        self.assertEqual(self.git("-C", str(self.repo), "reflog"), reflog)

    def test_missing_mod_is_cloned(self):
        shutil.rmtree(self.repo)
        self.assertIn("cloned", self.apply())
        self.assertEqual((self.repo / "main.js").read_text(), "initial\n")

    def test_local_changes_are_kept_and_other_mods_still_update(self):
        self.push_change()
        (self.repo / "main.js").write_text("local edits\n")
        (self.repo / "gpui-kit.d.ts").write_text("generated\n")
        self.assert_skipped("local changes", self.head())
        self.assertEqual((self.repo / "main.js").read_text(), "local edits\n")

    def test_unpushed_and_diverged_commits_are_kept(self):
        (self.repo / "local.js").write_text("local\n")
        self.commit(self.repo, "local commit")
        self.push_change()
        self.assert_skipped("not on origin/main", self.head())

    def test_rewritten_origin_resets_a_clean_published_checkout(self):
        self.git("-C", str(self.seed), "commit", "--amend", "-m", "amended")
        self.git("-C", str(self.seed), "push", "--force", "origin", "main")
        self.assertIn("reset to rewritten origin/main", self.apply())
        self.assertEqual(self.head(), self.git("-C", str(self.seed), "rev-parse", "HEAD"))

    def test_other_branch_and_foreign_origin_are_left_alone(self):
        self.push_change()
        self.git("-C", str(self.repo), "checkout", "-q", "-b", "feature")
        self.assert_skipped("is on branch feature", self.head())
        self.git("-C", str(self.repo), "checkout", "-q", "main")
        self.git("-C", str(self.repo), "remote", "set-url", "origin", "/nonexistent")
        self.assert_skipped("is not a checkout of", self.head())

    def test_update_failing_herdr_check_is_rolled_back(self):
        before = self.head()
        self.push_change("broken\n")
        self.assert_skipped("fails herdr-app check", before)

    def test_app_installs_only_when_missing(self):
        self.declare("herdr:app", PACKAGE)
        self.assertRegex(self.status(), r"app\s+1\.2\.3\s+installed")
        self.check.unlink()
        installer = self.root / "installer.sh"
        installer.write_text('#!/bin/sh\nset -eu\nprintf "#!/bin/sh\\necho herdr-app 9.9\\n" '
                             '>"$HOME/.local/bin/herdr-app"\nchmod +x "$HOME/.local/bin/herdr-app"\n')
        self.executable(self.bin / "curl", f'#!/bin/sh\nwhile [ "$1" != --output ]; do shift; done\n'
                                           f'cp "{installer}" "$2"\n')
        self.assertIn("would install the Herdr app", self.apply("--dry-run"))
        self.assertIn("installed the Herdr app", self.apply())
        self.assertRegex(self.status(), r"app\s+9\.9\s+installed")

    def test_folder_override_and_url_packages(self):
        self.declare(f"herdr:{URL}#renamed")
        self.assertIn("cloned", self.apply())
        self.assertTrue((self.repo.parent / "renamed/.git").is_dir())


if __name__ == "__main__":
    unittest.main()
