# `git-check-new-ignored`

`git-check-new-ignored` checks objects received from an isolated agent before an
owner reviews or signs them. It reports paths that become newly tracked while
matching the owner's trusted ignore policy. It does not approve exceptions,
run hooks, sign commits, publish refs, or change either repository.

## Trust and policy

The object repository must be a trusted Git directory that the owner controls,
such as the owner's own `.git` after fetching the candidate objects into it, or
an independently initialized bare receiver. This command is not a sandbox for
an attacker-created `.git` directory. The policy repository must be the owner's
trusted non-bare checkout.

Policy is fixed before checking:

- regular `.gitignore` blobs come from `BASE` in the policy repository;
- `.git/info/exclude` comes from the current policy repository;
- the global exclude comes from the policy repository's effective
  `core.excludesFile`, or the standard XDG/HOME default when it is unset.

Relative exclude paths resolve against the policy worktree root, even when a
subdirectory is supplied. Matching preserves the owner's effective
`core.ignoreCase` setting rather than the temporary repository's default.

An explicitly configured missing or unreadable global exclude is an error.
Candidate `.gitignore` changes therefore cannot relax policy. Trusted-base
`.gitignore` symlinks are not followed, matching Git's behavior.

## Usage

```console
git-check-new-ignored \
  --object-repo /absolute/trusted/review.git \
  --policy-repo /absolute/trusted/owner/repo \
  BASE TIP
```

`BASE` must resolve to the same trusted commit in both repositories. `TIP`
resolves only in the object repository. Both are fixed to commit IDs before
inspection, and replace objects are disabled. Bare-repository reads use an
explicit `--git-dir`; unrelated Git configuration and pathspec-mode environment
variables are removed from object and scratch operations. Owner configuration
is consulted only while resolving the effective global exclude file. Candidate
names are passed literally through NUL-delimited plumbing.

The supported range is deliberately narrow: `BASE..TIP` must be nonempty and
linear, and each commit must have exactly the preceding commit as its sole
parent. Empty ranges, merges, and unrelated histories are rejected rather than
flattened or partially checked. Every commit is inspected, including files
added and later deleted. Renames are treated as delete/add pairs.
Directory-only rules are evaluated against the incoming path type even when a
trusted nested `.gitignore` requires a conflicting directory in the policy
snapshot. New gitlinks/submodules, including conversions from tracked files,
are currently unsupported and cause a
fail-closed status `2`, rather than bypassing directory-only rules.

Exit status is `0` after a clean complete check, `1` after printing all ignored
additions, and `2` for invalid input, unsupported history, unreadable policy, or
Git errors. Findings include the fixed candidate commit, JSON-quoted path,
trusted rule origin, line, and pattern. A successful check prints fixed
`BASE`/`TIP` IDs and the checked commit count.

## `chelly-handoff`

`chelly-handoff` moves Git bundles between the owner's repository and a named
clone placed in the directory shared with the chelly VM (on Linux) or the
dedicated Podman machine (on macOS). Review and integration are
ordinary Git operations on a remote-tracking branch, so Magit or any Git client
can show the diff, cherry-pick the whole `BASE..handoff-ID/branch` range in
one step, or merge with the owner's usual signing configuration. The command keeps no state file: the remote `handoff-ID` in
the owner's repository is the only record.

```console
cd /absolute/project            # on the branch the agent should start from
chelly-handoff create [fix-issue-123 [COMMIT]]
chelly-handoff fetch [fix-issue-123]
chelly-handoff update [fix-issue-123]
chelly-handoff remove [fix-issue-123] [--force]
chelly-handoff where
chelly-handoff id fix-issue-123
chelly-handoff name x-...
```

`create` bundles the current `HEAD` and lets `chelly` clone it into
`/srv/chelly-workspaces/PROJECT/ID` on a branch with the owner's current
branch name, without `origin`, hooks, or the owner's Git configuration.
`PROJECT` is the owner's repository path relative to a `ghq.root` (`~/ghq`
when unset), such as `github.com/OWNER/REPO`, taken from its shared
Git directory rather than the checkout, so a linked worktree such as a git-wit
worktree uses the repository path, and the same `NAME` can be in use for
different projects at once. A repository outside every `ghq.root` is rejected.
`remove` also deletes the parent directories it leaves empty. `NAME` defaults to the current
branch name; pass it explicitly to run several workspaces from one branch. It
may be any text without control characters, such as a git-wit memo in Japanese
with spaces. The workspace directory, remote, and bundle use `ID` instead:
`NAME` itself when it starts with an ASCII letter or digit, contains only ASCII
letters, digits, `.`, `_`, or `-`, is a valid Git ref component, and does not
start with `x-`; otherwise `x-` followed by the lowercase hex of its UTF-8
bytes, so paths never carry other symbols and `ID` decodes back to `NAME`.
`ID` is at most 200 bytes. `create` then adds
the remote `handoff-ID` whose URL is a bundle file under
`.git/chelly-handoff/`, and records the fixed base and workspace path in
`remote.handoff-ID.chelly-base` and `remote.handoff-ID.chelly-workspace`.
An existing remote or a non-empty workspace is rejected without changes; an
empty workspace directory, such as a bind mount source prepared when chelly
starts, is used as is and counts as missing elsewhere. Uncommitted owner
changes are not transferred.

Submodules, including private ones, reach the agent without credentials:
`create` bundles the recorded commit of each top-level submodule that is
initialized in the owner's checkout and sends it separately. The agent side
initializes the submodule repository directly from the bundle, checks out the
commit detached, and moves its Git directory under `.git/modules`, so no
`submodule.*.url` points at a local path and `protocol.file.allow` stays at its
default. The submodule has no remote. A submodule that is not initialized in
the owner's checkout is skipped with a warning and stays empty; one that is
initialized but lacks the recorded commit stops `create` before the workspace
is made. While a bundle is created, the owner's submodule briefly holds the ref
`refs/chelly-handoff/transfer`. Nested submodules are not sent, and the agent is
expected only to read submodules: changes inside one make the workspace
unclean, so `fetch` refuses them. If sending a submodule fails, run
`remove --force` and `create` again.

`create` also works from a detached `HEAD`, as in a git-wit worktree. `NAME` is
then required, the agent workspace starts on a branch named `ID`, and no
branch is recorded in `remote.handoff-ID.chelly-branch`. Such a handoff
follows the detached `HEAD` instead of a branch: run `fetch`, integration, and
`update` from the same worktree.

`create NAME COMMIT` starts the workspace from `COMMIT` in the same way as a
detached `HEAD`, without moving the owner's `HEAD`, for example from a fetched
pull request head that no checkout needs. While the bundle is created, the
owner's repository briefly holds the ref `refs/chelly-handoff/ID`. Submodules
are not sent, because `COMMIT` is unrelated to the owner's checkout, and stay
empty.

`fetch` requires the agent workspace to be clean and ahead of the base. It
follows the agent's `HEAD` rather than a fixed branch, because agent harnesses
often start a branch before committing: it streams `BASE..HEAD` back as a
bundle, verifies it, and fetches it into `refs/remotes/handoff-ID/<branch>`
named after the agent's current branch, or after the recorded branch (`ID`
when none is recorded) when the agent's `HEAD` is detached. Remote-tracking refs left from an earlier fetch on
another branch name are dropped, so `handoff-ID/` always shows the single
current tip. It finally runs `git-check-new-ignored` with the owner's own Git
directory as the object repository. The exit status is the checker's, so
findings return `1` while the fetched ref stays available for inspection.
Repeat `fetch` after the agent adds commits. Histories that merge back or span
several branches are out of scope; the checker only accepts a linear range.

`update` moves the agent workspace to the current tip of the recorded branch in
the owner's repository, for long-lived workspaces such as a knowledge base that
the owner keeps changing. It refuses when the workspace has uncommitted changes
or a commit the owner has not fetched yet, so nothing is lost; run `fetch` and
integrate first. Integration rewrites commit IDs, so the workspace is not
rebased but replaced by the owner's tip: the workspace is put back on the
recorded branch at that tip as if freshly created, a branch the agent had
started is deleted, the recorded base moves to that tip, and all stale
remote-tracking refs under `handoff-ID/` are dropped. This also applies when
the tip is unchanged, for example after a fast-forward merge that kept the
agent's commit IDs; `update` reports "up to date" only when the workspace is
already on the recorded branch at the tip. The owner's checked-out branch does
not matter; the recorded branch is sent. Without a recorded branch, the `HEAD`
of the checkout where `update` runs is sent and the workspace is put back on
the branch `ID`.
`update` then sends every submodule whose recorded commit differs from the
base, in the same way as `create`, including submodules added since the base. A
submodule already initialized in the workspace, even by hand with a remote that
the transport cannot reach, receives the commit from the bundle and its remote
is never contacted. Each such submodule is sent as a full bundle. A submodule
removed by the new tip is left behind as an untracked directory. If sending
fails after the workspace has moved, the workspace is left unclean; run
`remove --force` and `create` again.

`remove` deletes the agent workspace, the remote, its remote-tracking refs, and
the bundle. Without `--force` it refuses when the workspace has uncommitted
changes or a `HEAD` that this repository has not fetched yet.

`where` prints `WORKSPACES/PROJECT` for the repository it runs in, so other
tools can list its workspaces without deriving `PROJECT` themselves.
`id` prints the `ID` of `NAME` and works outside any repository, so a
cross-repository launch can find the workspaces sharing that name.
`name` turns an `ID` back into its `NAME` and fails for an `ID` that `id`
never produces, so completion can offer workspace directories by name.

The owner's SSH agent and Git identity variables are not passed to the
transport, and nothing is ever pushed. `chelly` must be on the host
`PATH`; it is started from the workspace root so candidate development shells
are never evaluated for transport. The root is `/srv/chelly-workspaces` by
default, and `CHELLY_HANDOFF_WORKSPACES` overrides it.
