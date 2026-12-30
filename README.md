# mise-herdr

A [mise bootstrap package manager plugin](https://mise.jdx.dev/bootstrap/packages/plugins.html)
that keeps your own [Herdr](https://herdr.dev) mods, cloned from git, up to date in `~/.config/herdr-app/mods` (or `$HERDR_APP_HOME/mods`). Herdr's shipped mods are
never touched.

```toml
[bootstrap.plugins]
herdr = "https://github.com/FredrikMWold/mise-herdr"

[bootstrap.packages]
"herdr:FredrikMWold/herdr-issues" = "latest"             # mods/issues (owner/repo on GitHub)
"herdr:https://git.example.com/me/my-mod.git#mine" = "latest"  # mods/mine
```

Install the Herdr app itself with your system's package manager, such as `pacman:herdr-app`
on Omarchy. A mod's folder is its repository name without a leading `herdr-`; add `#folder` to choose another.

| mise command | What happens |
| --- | --- |
| `mise bootstrap packages status` | a mod is installed when its checkout has everything on origin's default branch |
| `mise bootstrap packages apply` | clones missing mods and updates outdated ones |
| `mise bootstrap packages upgrade` | the same as apply |
| `mise bootstrap packages prune --manager herdr` | removes mod checkouts that hold nothing unpublished |

mise only knows installed and missing packages, so an outdated mod is reported as missing.
Prune still recognizes outdated checkouts, but refuses unverified origins,
uncommitted changes, unpublished branches or tags, and stashes.

Mods are often developed in place, so an update never discards work. A mod is skipped with a
warning, without failing bootstrap, when it has uncommitted changes, commits that are not on
origin, another branch checked out, or an origin other than the declared one. A clean checkout
whose commits were all published is reset when origin's history was rewritten (a force push).
New code must pass `herdr-app check`; otherwise the mod is rolled back and the new clone removed.

Remote heads are looked up with `git ls-remote` in parallel and cached for 15 minutes in
`$XDG_CACHE_HOME/mise-herdr`; set `MISE_HERDR_REMOTE_TTL` (minutes, `0` disables the cache) to
change that. An unreachable origin counts as up to date.

`upgrade --dry-run` checks the live default branch without fetching, warns about unreachable
origins, and reports a checkout that already contains the remote HEAD as up to date.

Run the tests with `python3 -m unittest discover tests`.
