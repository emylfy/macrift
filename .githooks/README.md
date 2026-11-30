# dev hooks

One-time setup after fresh clone:

```sh
git config core.hooksPath .githooks
git config push.followTags true
```

## the model: version = release, not commit

`VERSION` is bumped **once per release, right before the push** — not on every commit. Day-to-day commits never touch it, so history stays free of version churn. Why not auto-bump in a push hook? Bumping `VERSION` needs a commit, and a `pre-push` hook can't inject a commit into the push that's already in flight. And the file must stay the source of truth because `macrift update` ships a tarball (no `.git`/tags) — end users only have the file. So the bump lives in a command you run.

- **`publish`** (`./.githooks/publish`) — **run this instead of `git push` to release**: bumps `VERSION` (calver `YY.MM` / `YY.MM.N`; new month resets, e.g. `26.05.7` → `26.06`), commits `chore(release): vX`, pushes `main`, waits for successful CI for that exact commit, then tags and publishes verified assets.
- **pre-push** — has no release side effects; tagging and publishing happen only through `publish`.

Plain **`git push`** ships code **without** a release — no bump, no new tag. Use it for WIP; use `publish` when you want users to see "update available".

The in-app changelog uses GitHub's compare API (`v<installed>...main`); since every release is tagged, the compare always resolves. `publish` disables `push.followTags` for both pushes so tags are sent only after their CI checks pass.

## optional release-pipeline integrations

Publishing requires authenticated `gh`. The existing git-cliff configuration remains available for preparing release notes manually.

- **[git-cliff](https://github.com/orhun/git-cliff)** — renders release notes from conventional commits (config in `cliff.toml`). The current publisher uses GitHub-generated notes; it does not invoke git-cliff automatically. Install: `brew install git-cliff`.
- **[gh](https://cli.github.com/)** — after the `v<VERSION>` tag push, creates a draft GitHub Release with generated notes. Install: `brew install gh && gh auth login`.

With `gh` authenticated, `./.githooks/publish` produces: a release commit with bumped `VERSION`, an annotated `v<VERSION>` tag, _and_ a GitHub Release page with human-readable notes — in one command. There is no tracked `CHANGELOG.md` — release history lives on the Releases page and in the in-app update changelog.

## checksummed asset + Homebrew formula

After the CI-verified tag is pushed, `publish` calls `scripts/release-assets.sh v<VERSION>`, which:

- builds a reproducible tarball `dist/macrift-<VERSION>.tar.gz` (`git archive` of the tag, stable `macrift/` top dir),
- writes its `.sha256`, and uploads both as draft release assets (this is the pinned, verified artifact the curl installer + in-app self-update download — never floating `main`),
- downloads both assets and verifies their checksum and bytes against the local build before publishing,
- renders `packaging/homebrew/macrift.rb.tmpl` (the formula source of truth) with the asset URL + sha256 and pushes `Formula/macrift.rb` to the tap.

Failures stop publication; upload/verification failures leave a draft for retry. Re-run `publish` at the same prepared commit, or `bash scripts/release-assets.sh v<VERSION>` for an existing tag (`--dry-run` previews actions). Public assets are verified without overwriting them. A failed tap update does not retract the already verified GitHub release.

**Tap bootstrap** (one-time): create an empty `emylfy/homebrew-macrift` repo, clone it as a sibling of this repo (or set `MACRIFT_TAP_DIR` to its path), and the next release renders the initial `Formula/macrift.rb` into it. The tap must have a clean working tree. Without the tap checkout, the asset still ships and the formula bump is skipped with a notice. Needs `gh` authed; the formula push uses your local git credentials (no CI secret).

## flagging manual actions

If an update needs the user to do something by hand, add a `Manual-Action:` trailer in the commit body:

```
fix: rework quarantine handling

Manual-Action: System Settings → Privacy → Full Disk Access → re-add Terminal
```

The update flow surfaces these in yellow above the regular changelog.
