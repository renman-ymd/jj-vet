# Where a check's programs come from, and the one place a command from the
# policy becomes a process: a check, its skip-if and the bootstrap all go
# through `argv` and `spawn`.

use policy.nu [runs-nu]

# For now always the machine's PATH. `apply` folds what the toolchain is into
# each check's identity, so that a pass is not reused across toolchains.
export def resolve [
  cfg: record
  root: string # the repository root, which a relative reference starts from
  state: string # where jj-vet keeps state for this repository
  fresh: bool # ignore anything remembered
]: nothing -> record {
  { kind: "path", ref: null, env: {}, hash: "", note: "" }
}

export def apply [cfg: record, tc: record]: nothing -> record {
  if ($tc.hash | is-empty) { return $cfg }
  $cfg | update checks { |p|
    $p.checks | each { |c|
      $c | update identity ($c.identity + $tc.hash | hash sha256 | str substring 0..15)
    }
  }
}

# Whether a check can run on this machine at all: properties of the machine,
# so evaluated once per run rather than per revision.
export def status [c: record, tc: record]: nothing -> record {
  let missing = (missing $c $tc)
  if ($missing | is-not-empty) {
    return { check: $c.name, status: "missing", reason: $"not on PATH: ($missing | str join ', ')" }
  }
  if $c.skip-if != null {
    let r = (spawn (argv $c.skip-if [] true false) $env.PWD null false $tc)
    if $r.status == "pass" {
      return { check: $c.name, status: "skip", reason: $c.skip-reason }
    }
  }
  { check: $c.name, status: "ok", reason: "" }
}

export def missing [c: record, tc: record]: nothing -> list<string> {
  with-env $tc.env { $c.requires | where { |bin| which $bin | is-empty } }
}

# Nushell code becomes the body of a `main` run by the nu running jj-vet, so
# that `$files` holds the matched paths and `$in` the description. A .nu
# script runs under that same nu, needing no shebang and no executable bit.
export def argv [command: any, files: list<string>, pass_files: bool, stdin: bool]: nothing -> list<string> {
  let shell = ([$nu.current-exe "--no-config-file"] ++ (if $stdin { ["--stdin"] } else { [] }))
  if ($command | describe) == "string" {
    return ($shell ++ ["-c" $"def main [...files: string] {\n($command)\n}" "--"] ++ $files)
  }
  let placed = (place $command $files $pass_files)
  if (runs-nu $command) { $shell ++ $placed } else { $placed }
}

export def spawn [
  argv: list<string>
  cwd: string
  stdin: any # string for input = "description", otherwise null
  verbose: bool
  tc: record
]: nothing -> record {
  let started = (date now)
  let result = (with-env $tc.env {
    cd $cwd
    if $verbose {
      # `complete` would capture the output --verbose exists to stream.
      let code = (try {
        if $stdin == null {
          ^($argv | first) ...($argv | skip 1)
        } else {
          $stdin | ^($argv | first) ...($argv | skip 1)
        }
        0
      } catch { 1 })
      { exit_code: $code, out: "" }
    } else {
      let r = (if $stdin == null {
        ^($argv | first) ...($argv | skip 1) | complete
      } else {
        $stdin | ^($argv | first) ...($argv | skip 1) | complete
      })
      { exit_code: $r.exit_code, out: (($r.stdout + $r.stderr) | str trim) }
    }
  })

  {
    status: (if $result.exit_code == 0 { "pass" } else { "fail" })
    seconds: (((date now) - $started) / 1sec)
    output: $result.out
  }
}

# `$files` marks where the matched paths go, and is dropped when there are
# none; otherwise they are appended.
def place [command: list<string>, files: list<string>, pass_files: bool]: nothing -> list<string> {
  let given = (if $pass_files { $files } else { [] })
  if ("$files" in $command) {
    $command | each { |a| if $a == "$files" { $given } else { [$a] } } | flatten
  } else {
    $command ++ $given
  }
}
