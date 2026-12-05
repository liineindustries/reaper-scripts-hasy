---
name: send-update
description: Release changed REAPER scripts to the ReaPack index. Bumps the patch version (or minor/major), writes the changelog, commits, rebuilds index.xml with reapack-index and pushes to GitHub.
argument-hint: "[minor|major] [script name] [changelog text]"
disable-model-invocation: true
---

# send-update

Publish a new version of the scripts in this repo to ReaPack.

Arguments (all optional, in any order): `$ARGUMENTS`

- `minor` or `major`: bump that part instead of the patch (default: patch, `0.1.1` → `0.1.2`).
- A script name or part of one (e.g. `PluginPicker`): release only that script.
- Any other text: use it as the changelog. One line per item; split on `;` if several are given.

## Repo facts

- Repo root: the folder containing `index.xml`. Scripts live in category folders (`FX/`, `Items/`, …). ReaPack uses the folder name as the category.
- `reapack-index` is **not on PATH**. Use `/opt/homebrew/lib/ruby/gems/4.0.0/bin/reapack-index`. It needs `pandoc` (installed with Homebrew).
- GitHub remote: `liineindustries/reaper-scripts-hasy`. Pushing works through a repo-local credential helper that returns the `liineindustries` token. Don't change it, and don't switch the active `gh` account.
- Each script has a header like:

  ```lua
  -- @description Plugin Picker - visual plugin browser
  -- @author Hasy Miller
  -- @version 0.1.1
  -- @changelog
  --   Code cleanup (no functional changes).
  ```

  Some scripts also have a constant like `local VERSION = '0.1.1'` that must stay in sync with `@version`.

## Steps

1. **Sync first.** From the repo root, run `git pull --rebase`. If that fails because of a conflict, stop and tell the user.

2. **Find what changed.** For each script already in `index.xml`, the last `<source>` URL for that package contains the commit it was released from (`.../raw/<commit>/<path>`). A script needs a release when either of these shows changes:
   - `git diff --name-only <commit> HEAD -- <path>` (committed changes)
   - `git status --porcelain -- <path>` (uncommitted changes)

   Scripts with a `@version` header that aren't in `index.xml` yet are **new**: release them at their current version without bumping.
   If a script name was given, consider only matching scripts. If nothing needs a release, say so and stop.

3. **Show the plan before changing anything.** For each script, give the current → new version and the changelog you'll use. If no changelog text was given, draft short, user-facing lines from:
   - `git log --format=%s <commit>..HEAD -- <path>`
   - the uncommitted diff

   Leave out commits that only touch the index or README.
   Proceed without waiting for confirmation, since the user invoked this on purpose. But if the changes look unfinished (syntax-looking errors, debug prints, TODO markers added in the diff), stop and ask.

4. **Bump each changed script.**
   - Update `-- @version X.Y.Z`. For a patch bump, increment Z. For `minor`, increment Y and set Z to 0. For `major`, increment X and set Y and Z to 0.
   - Replace the whole `-- @changelog` block, i.e. the indented `--   ` lines that follow it, with the new changelog lines, each written as `--   <line>`.
   - If the file has `local VERSION = '<old version>'`, set it to the new version.
   - Don't touch `@author`, `@description`, `@about` or `@link`.

5. **Check.** Run `<reapack-index> --check -w`. It must report 0 failures. If it fails, fix the header problem it names, or stop and report.

6. **Commit the release.** Stage the script files, including any uncommitted script changes being released, and commit with the message `<Script title> <new version>`, e.g. `Plugin Picker 0.1.2`. For several scripts, use `Release: Plugin Picker 0.1.2, Other Script 1.0.1`. Don't stage unrelated files.

7. **Rebuild the index.** Run `<reapack-index> --commit --no-progress`. It commits `index.xml` itself. Check that `index.xml` now has the new `<version name="...">` for each script.

8. **Push.** Run `git push`. If it's rejected because GitHub has newer commits, run `git pull --rebase` and push again. **Never force-push.**

9. **Verify.** For each released script, take the newest `<source>` URL from `index.xml`, `curl -sL` it, and confirm the `@version` line shows the new version.

10. **Report** in a few lines:
    - each script with its old → new version
    - the changelog
    - the release and index commit hashes
    - a reminder: in REAPER, run **Extensions → ReaPack → Synchronize packages**. GitHub caches the index for a few minutes.
