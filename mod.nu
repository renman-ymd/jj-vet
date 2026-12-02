#!/usr/bin/env nu

# Reached through the bin/jj-vet symlink, a bare `path self` reports the
# symlink's own directory, and every `use` below would look for bin/lib.
const ROOT = (path self | path expand | path dirname)
const SELF = (path self | path expand)

use $"($ROOT)/commands"
use $"($ROOT)/lib/log.nu" [err]
use $"($ROOT)/lib/runner.nu"
use $"($ROOT)/lib/version.nu" [require-nushell]

def self-cmd []: nothing -> list<string> {
  [$nu.current-exe "--no-config-file" $SELF]
}

const VERDICT = "jj-vet: "

# Interactively, returning an exit code would print a stray `0`.
def raise [code: int, msg: string]: nothing -> nothing {
  if $code != 0 { error make --unspanned { msg: ($VERDICT + $msg) } }
}

# Run as a script, a raised error has nowhere to surface: nushell renders one
# only for the module commands. Without this, a refusal — or a git hook that
# could not read the repository — would be an exit code and nothing else. A
# run that merely ended in a red verdict has already said so itself.
def fail [e: record]: nothing -> nothing {
  let msg = ($e | get -o msg | default "")
  if not ($msg | str starts-with $VERDICT) { err (if ($msg | is-empty) { "failed" } else { $msg }) }
  exit 1
}

# Run a stage of this repository's checks over a revset.
export def vet [
  --stage (-s): string = "push" # stage to run: push, ci, or any name the repo invents
  --revisions (-r): string # revset to check (default: the unpushed commits)
  --here # check the working copy as it is, instead of isolated checkouts
  --fix # run jj fix over the same revisions first
  --no-cache # ignore remembered green results
  --only: string = "" # run only these checks (comma-separated)
  --jobs (-j): int = 1 # revisions to check in parallel; above 1, output is captured
  --verbose # stream each check's output instead of showing it only on failure
  --strict # a check that cannot run here fails instead of being skipped
  --vcs: string = "" # force jj or git, instead of reading the repository
]: nothing -> nothing {
  require-nushell
  raise (
    commands vet invoke (self-cmd) $vcs $stage $revisions $here $fix $no_cache (
      $only | split row "," | where { |s| ($s | str trim) != "" }
    ) $verbose $jobs $strict
  ) "checks failed"
}

# Checks a stage would run here, without running any of them.
export def checks [
  stage: string = "push" # stage to list
  --json # one line of JSON, for a CI matrix
  --vcs: string = "" # force jj or git, instead of reading the repository
]: nothing -> any {
  require-nushell
  let rows = (commands checks invoke $stage $vcs)
  if $json { $rows | to json --raw } else { $rows }
}

# The policy with every default applied, as jj-vet reads it.
export def policy [
  file?: string # a policy file, read with no repository around it (default: this repository's)
  --json # one line of JSON
  --vcs: string = "" # force jj or git, instead of reading the repository
]: nothing -> any {
  require-nushell
  let read = (commands policy invoke $file $vcs)
  if $json { $read | to json --raw } else { $read }
}

# Run the push stage over what would be published, then `jj git push`.
export def --wrapped push [...rest: string]: nothing -> nothing {
  if ("--help" in $rest) or ("-h" in $rest) {
    print (push-help)
    return
  }
  require-nushell
  raise (commands push invoke (self-cmd) $rest) "push aborted"
}

# Write a starting jj-vet.toml in this repository.
export def init [
  --detect # start from a hook runner already configured here
  --force # overwrite an existing file
  --vcs: string = "" # force jj or git, instead of reading the repository
]: nothing -> nothing {
  require-nushell
  raise (commands init invoke $detect $force $vcs) "nothing written"
}

# Wire jj-vet in: the two jj aliases, or the git hooks, whichever this is.
export def install [
  --format: string = "both" # toml, nix, or both; jj only
  --on-path # emit the bare name, for when jj-vet is on PATH; jj only
  --write # write them with `jj config set --user` instead of printing; jj only
  --vcs: string = "" # force jj or git, instead of reading the repository
]: nothing -> nothing {
  require-nushell
  raise (
    commands install invoke (self-cmd) $format $on_path $write $vcs
  ) "not installed"
}

# Shell completions for the jj aliases. Nushell only — see --help.
export def completions [
  shell: string = "nushell" # nushell
  --vet-alias: string = "vet" # name you gave the vet alias
  --push-alias: string = "push" # name you gave the push alias
]: nothing -> string {
  require-nushell
  commands completions invoke $shell $vet_alias $push_alias
}

# Report what jj-vet can and cannot do in this repository.
export def doctor [
  --vcs: string = "" # force jj or git, instead of reading the repository
]: nothing -> nothing {
  require-nushell
  raise (
    commands doctor invoke $SELF $vcs
  ) "this repository has a problem"
}

# Run a git hook. `jj-vet install` writes these into .git/hooks; the pre-push
# one is fed the refs git is about to send, on stdin, which reaches a script
# only when nu was started with --stdin. Without it there is nothing to read,
# and reading nothing would let every push through.
export def "hook pre-push" []: [nothing -> nothing, string -> nothing] {
  let refs = $in
  require-nushell
  if $refs == null {
    error make --unspanned {
      msg: ("the pre-push hook must start nu with --stdin, or it cannot see what is pushed;"
        + " run `jj-vet install` to write it again")
    }
  }
  raise (commands hook pre-push (self-cmd) $refs) "push aborted"
}

export def "hook commit-msg" [
  file: string # the file holding the proposed message
]: nothing -> nothing {
  require-nushell
  raise (commands hook commit-msg $file) "commit aborted"
}


export def main []: nothing -> nothing {
  print $"jj-vet — local checks for jj and git repositories

  (ansi cyan)jj vet(ansi reset) [--stage S] [-r REVSET] [--here] [--fix]   run a stage
  (ansi cyan)jj push(ansi reset) [jj git push args…] [--no-verify]        gate, then publish

In a git repository the gate is the pre-push hook instead, and `jj-vet vet` is
how you run a stage by hand.

  (ansi cyan)jj-vet checks(ansi reset) [stage] [--json]         list a stage without running it
  (ansi cyan)jj-vet policy(ansi reset) [file] [--json]          the policy, every default applied
  (ansi cyan)jj-vet init(ansi reset) [--detect]                write a jj-vet.toml here
  (ansi cyan)jj-vet install(ansi reset)                        the jj aliases, or the git hooks
  (ansi cyan)jj-vet completions(ansi reset) nushell            completions for those aliases
  (ansi cyan)jj-vet doctor(ansi reset)                         what works here, what does not

Add --help to any of them. Policy lives in jj-vet.toml, at the repository root,
and is the same file whichever of the two you drive. In nushell, `use ($ROOT)`
gives the same commands with native help.

Documentation: https://renman-ymd.github.io/jj-vet/"
}

def push-help []: nothing -> string {
  $"jj push [jj git push arguments…]

Runs the push stage over exactly what `jj git push` would publish, then
publishes it. Unknown arguments go to jj untouched.

  --no-verify     publish without running anything
  --no-tug        do not move the nearest bookmark forward
  --fix           run jj fix over reachable\(@, mutable\()) first
  --stage S       run a stage other than push
  --only NAME     run only this check \(repeatable)
  --no-cache      ignore remembered green results
  --jobs N        check N revisions in parallel
  --verbose       stream each check's output
  --dry-run       forwarded to jj; asks what would be pushed and runs nothing"
}

# Unexported on purpose: exporting them would put `jj-vet main vet` in the
# module's namespace, and a script dispatches `main <sub>` either way.

def "main vet" [
  --stage (-s): string = "push"
  --revisions (-r): string
  --here
  --fix
  --no-cache
  --only: string = ""
  --jobs (-j): int = 1
  --verbose
  --strict
  --vcs: string = ""
]: nothing -> nothing {
  try {
    (vet --stage $stage --revisions $revisions --here=$here --fix=$fix
        --no-cache=$no_cache --only $only --jobs $jobs --verbose=$verbose
        --strict=$strict --vcs $vcs)
  } catch { |e| fail $e }
}

def "main checks" [stage: string = "push", --json, --vcs: string = ""]: nothing -> nothing {
  try { print (checks $stage --json=$json --vcs $vcs) } catch { |e| fail $e }
}

def "main policy" [file?: string, --json, --vcs: string = ""]: nothing -> nothing {
  try { print (policy $file --json=$json --vcs $vcs) } catch { |e| fail $e }
}

def --wrapped "main push" [...rest: string]: nothing -> nothing {
  try { push ...$rest } catch { |e| fail $e }
}

def "main init" [--detect, --force, --vcs: string = ""]: nothing -> nothing {
  try { init --detect=$detect --force=$force --vcs $vcs } catch { |e| fail $e }
}

def "main install" [
  --format: string = "both"
  --on-path
  --write
  --vcs: string = ""
]: nothing -> nothing {
  try { install --format $format --on-path=$on_path --write=$write --vcs $vcs } catch { |e| fail $e }
}

def "main hook pre-push" []: [nothing -> nothing, string -> nothing] {
  let refs = $in
  try { $refs | hook pre-push } catch { |e| fail $e }
}

def "main hook commit-msg" [file: string]: nothing -> nothing {
  try { hook commit-msg $file } catch { |e| fail $e }
}

def "main completions" [
  shell: string = "nushell"
  --vet-alias: string = "vet"
  --push-alias: string = "push"
]: nothing -> nothing {
  try { completions $shell --vet-alias $vet_alias --push-alias $push_alias } catch { |e| fail $e }
}

def "main doctor" [--vcs: string = ""]: nothing -> nothing {
  try { doctor --vcs $vcs } catch { |e| fail $e }
}

def "main __revision" []: nothing -> nothing {
  if ($env | get -o JJ_VET_PLAN) == null {
    err "__revision is run by jj-vet itself, inside jj run"
    exit 2
  }
  exit (runner revision)
}
