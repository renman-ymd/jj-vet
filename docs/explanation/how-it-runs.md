---
title: How a run works
weight: 2
---

What happens between `jj vet` and the summary line, and why each step is done
the way it is. The [policy reference](../reference/policy.md) lists the keys;
this page explains what they do to a run.

## Everything that can be settled without a checkout is settled first

A checkout costs time, so jj-vet decides as much as it can in the repository
itself before making one:

1. It reads the policy and renders its filesets and formatters into jj's
   repository configuration.
2. It selects the checks of the stage, minus disabled ones and those `--only`
   leaves out.
3. It evaluates `requires` and `skip-if` once for the whole run. A check that
   cannot run here is reported once, with `—` in place of a change id.
4. For each remaining check and revision, it asks jj which changed paths match
   `paths`. A check with nothing to look at is skipped for that revision.
5. It looks up the cache. A check this commit already passed, under the same
   identity, is reported as cached.

Description checks need no checkout at all: the description comes from
`jj log`. A revision with nothing left to run is never checked out.

## Each revision gets one isolated copy

What remains goes to a single `jj run --ignore-changes` call over all the
revisions that still have work. `jj run` checks each revision out into a copy
under `.jj/run/` and starts jj-vet inside it, which runs that revision's
checks one after another, in the order the policy declares them.

Your working copy is never touched and never has to be clean. No colocated git
repository is involved.

The copy holds tracked files only: no `node_modules`, no `target/`, no
virtual environment. That is what `[bootstrap]` is for. It runs in the copy
before the checks, and runs again only when its command, the toolchain, or one
of its `fingerprint` files changes. `jj run` reuses copies between revisions and
between runs, so an incremental build stays incremental.

All checks of a revision share its copy, so a file written by one check is
there for the next. A policy can rely on this to build once and then test the
build. It is also why a check should not assume the copy is clean.

Some tools cannot run in such a copy: pre-commit, lefthook and hk expect a git
repository. Give those checks `workspace = true`, and they run in your working
copy instead. They then describe your working copy, not the commit being
checked. Under git, `workspace = true` means a real git working tree, which is
where those tools work best.

## Failures stop the run at the broken commit

Every check of a revision runs, even after one fails, so a single pass reports
everything wrong with that commit. Revisions are checked oldest first, and the
run stops after the first one with a failure. In a stack of five commits where
the second breaks the build, you see the second commit's failures, not the same
failure five times.

Checks with `workspace = true` run before the isolated ones, for every
revision; if one fails, the isolated checks do not start.

## The cache remembers passes by commit

A commit id names a tree and a history, so "this commit passed this check"
stays true as long as the check itself is unchanged. jj-vet keeps one marker
file per passing check and commit, under the check's identity: a hash of
everything that could change the verdict. The [policy
reference](../reference/policy.md#the-cache) lists what goes into it.

Because the identity covers only what affects the verdict, editing a comment,
a `doc`, or the stages a check belongs to forgets nothing, and adding a new
check forgets nothing about the others. Changing a command forgets exactly
that command's passes.

The cache cannot see what lives outside the repository: a formatter upgraded on
`PATH`, or a lockfile left out of the bootstrap's `fingerprint`. A devShell
toolchain closes most of that gap, because the devShell's environment is part
of the identity, so a `flake.lock` bump forgets the passes that depended on
it. For the rest there is `--no-cache`, and `cache = false` for a check whose
result depends on the outside world.

## Formatting is never applied behind your back

`[format.*]` declares formatters, and jj-vet renders them into jj's
configuration so that `jj fix` applies them, with jj's own fileset matching and
line ranges. The gate does not run them. `jj fix` rewrites the commits it
formats and every commit above them, and a push that silently changed what it
was about to publish would be a surprise, even an undoable one. `--fix` is how
you ask for it.
