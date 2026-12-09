const LIB = path self "../lib"
use $"($LIB)/log.nu" *
use $"($LIB)/jj.nu"
use $"($LIB)/git.nu"
use $"($LIB)/vcs.nu"
use $"($LIB)/policy.nu"
use $"($LIB)/render.nu"
use $"($LIB)/legacy.nu"
use $"($LIB)/toolchain.nu"
use $"($LIB)/tools.nu" [JJ]

const HOOKS = ["pre-push" "commit-msg"]

export def invoke [entry: string, backend: string]: nothing -> int {
  title "environment"
  line "jj" (jj version)
  line "nushell" $"nu (version | get version) at ($nu.current-exe)"
  line "jj-vet" $entry
  line "on PATH" (if (which jj-vet | is-not-empty) { "yes" } else { "no — aliases and hooks name nu and mod.nu instead" })

  let repo = (try { vcs locate $backend } catch { null })
  if $repo == null {
    print ""
    warn "not inside a jj or git repository — run this again from one to check its policy"
    return 0
  }

  print ""
  title "repository"
  line "root" $repo.root
  line "driven with" $repo.backend

  if $repo.backend == "jj" {
    line "alias jj vet" (alias-of "vet")
    line "alias jj push" (alias-of "push")
    line "colocated" (
      if (($repo.root | path join ".git") | path exists) { "yes" } else {
        "no — a git-based hook runner (pre-commit, lefthook, hk) cannot run here"
      }
    )
  } else {
    line "jj repository" (
      if (made $repo) { $repo.jj_root } else { $"($repo.jj_root) — not made yet, the first run makes it" }
    )
    line "refs left" (refs-note $repo.root)
    for name in $HOOKS { line $"hook ($name)" (hook-state $repo $name) }
  }

  let code = (policy-report $repo)
  leftovers $repo
  $code
}

def policy-report [repo: record]: nothing -> int {
  let file = (policy find $repo.root)
  if $file == null {
    line "policy" (
      if $repo.backend == "jj" {
        "none — `jj push` here behaves exactly like `jj git push`"
      } else {
        "none — the hooks let every push and every message through"
      }
    )
    return 0
  }

  let cfg = (try { policy load $repo.root } catch { |e|
    line "policy" $"($file) — (ansi red)invalid(ansi reset)"
    print ($e | get -o rendered | default $e.msg)
    return 1
  })

  line "policy" $file
  line "checks" (
    $cfg.checks
    | group-by { |c| $c.stages | str join "+" }
    | transpose stage items
    | each { |r| $"($r.stage): ($r.items | get name | str join ', ')" }
    | str join "; "
  )
  line "formatters" (
    if ($cfg.format | columns | is-empty) {
      "none"
    } else if $repo.backend == "git" {
      ($cfg.format | columns | str join ", ") + " — declared, but --fix needs jj"
    } else {
      $cfg.format | columns | str join ", "
    }
  )
  line "bootstrap" (
    if $cfg.bootstrap == null { "none" } else { command-text $cfg.bootstrap.command }
  )

  line "repo config" (
    if not (made $repo) { "not written yet — the first run writes it" } else {
      cd $repo.jj_root
      match (try { render status $cfg } catch { |e| $e.msg }) {
        "absent" => "not written yet — the next run writes it"
        "stale" => "out of date — the next run rewrites it"
        $other => $other
      }
    }
  )

  let state = ($repo.jj_root | path join ".jj" "jj-vet")
  let tc = (toolchain resolve $cfg $repo.root $state false --read-only)
  line "toolchain" (
    if $tc.kind == "nix" { $"the devShell ($tc.ref)" } else if ($tc.note | is-empty) { "PATH" } else {
      $"PATH — ($tc.note)"
    }
  )
  let missing = ($cfg.checks | each { |c| toolchain missing $c $tc } | flatten | uniq)
  line "missing tools" (if ($missing | is-empty) { "none" } else { $missing | str join ", " })
  0
}

def hook-state [repo: record, name: string]: nothing -> string {
  let path = (git hooks-dir $repo.root $repo.git_dir | path join $name)
  if not ($path | path exists) { return "not installed — run `jj-vet install`" }

  let body = (open --raw $path)
  if not ($body | str contains "jj-vet") { return $"($path) — written by something else" }

  # The hook holds the absolute paths it was installed with, and a nix rebuild
  # moves them. It falls back to PATH, so a stale one still works in a
  # terminal and fails in a GUI client, which is the confusing half. An sh hook
  # spells them nu='…', a Nushell one `let … = r#'…'#`.
  let stale = (
    $body
    | lines
    | parse --regex "^\\s*(?:nu=|entry=|let interpreter = r#|let entry = r#)'(?<path>[^']*)'#?$"
    | get path
    | where { |p| not ($p | path exists) }
  )
  if ($stale | is-empty) {
    $path
  } else {
    $"($path) — points at ($stale | str join ', '), which has moved; run `jj-vet install`"
  }
}

def command-text [command: any]: nothing -> string {
  if ($command | describe) == "string" { $command | str trim } else { $command | str join " " }
}

def leftovers [repo: record]: nothing -> nothing {
  if (made $repo) { cd $repo.jj_root }
  let hooks = (if $repo.backend == "git" { git hooks-dir $repo.root $repo.git_dir } else { null })
  let found = (legacy find $repo $hooks)
  if ($found | is-empty) { return }

  print ""
  title "left by jj-ci, jj-vet's former name"
  for f in $found {
    line $f.what $f.where
    info $f.fix
  }
}

# Under git, whether a run has made jj-vet's own repository yet. Under jj it is
# the user's, and always there.
def made [repo: record]: nothing -> bool {
  ($repo.jj_root | path join ".jj") | path exists
}

def refs-note [root: string]: nothing -> string {
  $"(git keep-refs $root) under refs/jj/ — jj pins what it imports, and jj-vet tidies them as they build up"
}

def alias-of [name: string]: nothing -> string {
  let r = (^$JJ config list $"aliases.($name)" | complete)
  if $r.exit_code != 0 or ($r.stdout | str trim | is-empty) {
    "not installed — run `jj-vet install`"
  } else {
    $r.stdout | str trim | str replace --regex '^[^=]*=\s*' ''
  }
}

def line [key: string, value: string] {
  print $"  ($key | fill -a l -w 15) ($value)"
}
