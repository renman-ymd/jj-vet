# The `jj-vet.toml` file

Every repository using [jj-vet](../README.md) declares its own policy in
`jj-vet.toml` at the repository root. It is versioned,
so the policy travels with the code and is reviewed with it.

One run uses one policy: the file is read once, from your working copy, and
applies to every revision in scope — checking a stack does not mean running each
commit against whatever policy it happened to carry.

`jj-vet init` writes a commented starting point; `jj-vet init --detect` starts from
a pre-commit, lefthook, hk or prek config already in the repository.

```toml
[jj-vet]
version = 1
autodetect = false     # with no [checks], detect pre-commit/lefthook/hk/prek
toolchain = "./nix#ci" # optional: a devShell every check runs in, where Nix is

[filesets]             # rendered into jj's [fileset-aliases]
SRC = 'root-glob:"src/**/*.ts" ~ root-glob:"**/node_modules/**"'

[bootstrap]            # run inside the isolated copy before any check
command = ["bun", "install", "--frozen-lockfile"]
fingerprint = ["bun.lock"]

[format.prettier]      # rendered into jj's [fix.tools], driving `jj fix`
command = ["bunx", "prettier", "--stdin-filepath=$path"]
patterns = ["SRC"]

[checks.typecheck]
command = ["bun", "run", "typecheck"]
```

Two worked examples ship beside this file: [a Bun and Turbo
monorepo](../examples/bun-monorepo.jj-vet.toml) and [a Rust
crate](../examples/rust.jj-vet.toml).

## Check keys

| Key | Default | Meaning |
| --- | --- | --- |
| `command` | required | Nushell code (a string), or a program and its arguments (a list). See [Commands](#commands) |
| `stages` | `["push"]` | `push` (the gate), `ci` (`jj vet --stage ci`), or any name you invent |
| `scope` | `"tip"` | `tip`: the commit being published. `each`: every published commit |
| `input` | `"files"` | `description`: the commit description arrives on stdin; no checkout unless `workspace = false` |
| `paths` | `[]` | filesets; the check is skipped when the revision changed nothing matching |
| `pass-files` | `true` | hand the matched paths to a list `command` (`false` = use `paths` only to decide) |
| `requires` | `[]` | binary names; the check is skipped, with a reason, when one is not on `PATH` |
| `skip-if` | none | a command, as for `command`; exit 0 means skip |
| `skip-reason` | `"skip-if matched"` | what the skipped line says |
| `cache` | `true` | remember that this commit passed this check |
| `workspace` | `false` (`true` for `input = "description"`) | run in the real working copy instead of an isolated one |
| `enabled` | `true` | |
| `doc` | `""` | a note to your future self |

`scope` defaults to `each` when `input = "description"`: a description belongs
to one commit, so checking only the tip would leave the commits underneath
unvalidated.

**`scope` is not a statement about history.** It says how many of the revisions
*already in scope* a check visits, and the revset decides what is in scope. Over
a single revision, `each` and `tip` do the same work — which is why a
`scope = "each"` check costs nothing in a CI job that checks one commit. See
[github-actions.md](./github-actions.md).

## Commands

A check's `command`, its `skip-if`, and `[bootstrap]`'s `command` take one of
two forms.

**A string is Nushell code**, run by the same `nu` that runs jj-vet, without
your Nushell configuration. The matched paths are in `$files`, and a
description check finds the description in `$in`:

```toml
[checks.todo]
command = "rg --fixed-strings TODO ...$files"
paths = ["SRC"]

[checks.subject]
command = "if ($in | lines | first | str length) > 72 { error make { msg: 'subject over 72' } }"
input = "description"
```

The code fails the check by exiting non-zero, by raising an error, or by an
external command failing. It needs no `requires = ["nu"]`, and it runs the same
on Windows, where `sh` and `awk` are not there to be called.

**A list is a program and its arguments.** The matched paths are appended, or
put where a `"$files"` element stands, unless `pass-files = false`. A list whose
program is a `.nu` file runs under jj-vet's `nu` too: `["scripts/links.nu"]`
needs no shebang and no executable bit, and its `def main [...files]` receives
the matched paths.

Nushell makes no promise of stability between minor versions, so Nushell code in
a policy can break when the Nushell running jj-vet is upgraded; a check's cached
passes are forgotten when it is.

## The toolchain

By default a check's programs come from your `PATH`, and `requires` says which
ones it needs. `toolchain` names a Nix devShell instead, as a flake reference;
one starting with `.` is relative to the repository root:

```toml
[jj-vet]
toolchain = "./nix#ci"
```

Where Nix is installed, every check, `skip-if` and bootstrap then runs in that
devShell's whole environment, as `nix develop` would give it, with your `PATH`
after the devShell's own. jj-vet reads it once with `nix print-dev-env` and
reuses it until the flake's `flake.nix` or `flake.lock` changes, or until you
pass `--no-cache`. The devShell is part of each check's identity, so a lock
bump forgets exactly the passes it should — the one thing the cache cannot see
when tools come from `PATH`.

Where Nix is not installed, on Windows for one, or where it cannot build the
devShell, checks run from `PATH` as before, and the run says so; `--strict` does
not fail on that, but a program missing from `PATH` still fails a strict run.
Nix is never required.

One cost to know: in a jj repository without `.git`, Nix copies a flake's whole
directory into its store, `.jj/` included, each time the flake changes. A
devShell in a flake of its own, in a subdirectory such as `./nix`, copies only
that; jj-vet warns when it is about to copy `.jj/`.

## Stages

A stage is just a name. `push` is what the [`jj push`](./commands.md) gate runs;
everything else you invoke with `jj vet --stage <name>`, and the GitHub action
defaults to `ci`.

Splitting them is the point: the gate can hold checks written for a laptop —
`skip-if` on a missing docker daemon, a fast subset — while `ci` holds what a
build must enforce. A check can sit in several stages at once.

## Formatters

`[format.<name>]` is jj's own `fix.tools` schema — `command`, `patterns`,
`enabled`, `line-range-arg`, `run-tool-if-zero-line-ranges` — declared where it
can be versioned. jj-vet renders it into the repo-level jj config, so `jj fix`
works natively: jj's fileset matching, its deduplication across revisions, its
line ranges, none of jj-vet in the hot path.

Since jj 0.44 the repo-level config lives *outside* the repository
(`~/.config/jj/repos/<hash>/config.toml`), unversioned and per-machine, and jj
has no `include` mechanism. Rendering is how a versioned declaration reaches it.
The block is written between markers and refreshed whenever `jj-vet.toml`
changes; anything outside the markers is left alone, and jj-vet refuses to render
if the file declares `[fix.tools]` or `[fileset-aliases]` of its own rather than
silently producing TOML that means something else.

## The same file under git

Nothing in `jj-vet.toml` names a version control system, and nothing here has a
git-only spelling: filesets stay jj filesets, because jj is what matches them
either way. Two keys mean slightly more under git than under jj:

- `[format.*]` is still read and still rendered, but `--fix` is refused there,
  since a rewritten commit would exist only inside jj-vet's own repository.
- `workspace = true` runs the check in a real git working copy, with an index
  and a `.git`. The runners that cannot work under jj — pre-commit, lefthook,
  hk — work under it.

[git.md](./git.md) has the rest.

## Filesets: use `root-glob:`, not `glob:`

`glob:` is resolved against the directory you are standing in. `glob:"**/*.ts"`
from `apps/backend/` matches only that subtree, and an exclusion written for the
repository root does not apply. `root-glob:` and `root-file:` are
workspace-relative and mean the same thing everywhere.

Filesets support `{a,b}` alternation, `|`, `&`, `~` and parentheses, and aliases
may refer to other aliases.
