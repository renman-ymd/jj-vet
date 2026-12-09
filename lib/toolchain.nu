# Where a check's programs come from, and the one place a command from the
# policy becomes a process: a check, its skip-if and the bootstrap all go
# through `argv` and `spawn`.

use log.nu [warn]
use policy.nu [runs-nu]

# Variables `nix develop` itself leaves alone: they describe the build sandbox,
# not the tools.
const IGNORED = [
  BASHOPTS HOME NIX_BUILD_TOP NIX_ENFORCE_PURITY NIX_LOG_FD NIX_REMOTE PPID SHELL SHELLOPTS
  SSL_CERT_FILE NIX_SSL_CERT_FILE TEMP TEMPDIR TERM TMP TMPDIR TZ UID PWD OLDPWD SHLVL
]

# The machine's PATH, unless the policy names a devShell and Nix is here to
# build it. A devShell that cannot be had falls back to PATH, saying why in
# `note`. `apply` folds the toolchain into each check's identity, so that a pass
# is never reused across toolchains.
export def resolve [
  cfg: record
  root: string # the repository root, which a relative reference starts from
  state: string # where jj-vet keeps state for this repository
  fresh: bool # ignore anything remembered
  --read-only # remember nothing new
]: nothing -> record {
  if ($cfg | get -o toolchain) == null { return (on-path "") }
  if (which nix | is-empty) {
    return (on-path $"the policy names the devShell ($cfg.toolchain), and Nix is not installed here")
  }

  let ref = (absolute-ref $cfg.toolchain $root)
  let saved = ($state | path join "toolchain" $"(key $ref).json")
  let vars = (if (not $fresh) and ($saved | path exists) {
    open $saved
  } else {
    warn-on-copy $cfg.toolchain $ref
    let r = (
      ^nix --extra-experimental-features "nix-command flakes" print-dev-env --json $ref
      | complete
    )
    if $r.exit_code != 0 {
      let why = ($r.stderr | str trim | lines | last 5 | str join "\n  ")
      return (on-path $"nix could not build the devShell ($cfg.toolchain):\n  ($why)")
    }
    let v = ($r.stdout | from json | get variables)
    if not $read_only {
      mkdir ($saved | path dirname)
      $v | to json --raw | save --force --raw $saved
    }
    $v
  })

  let exported = (
    $vars
    | transpose name v
    | where { |r| $r.v.type == "exported" and $r.name not-in $IGNORED }
    | reduce --fold {} { |r, acc| $acc | insert $r.name $r.v.value }
  )
  let shell_path = ($exported | get -o PATH | default "" | split row (char esep) | where { |p| $p != "" })
  {
    kind: "nix"
    ref: $cfg.toolchain
    env: ($exported | reject -o PATH | insert PATH ($shell_path ++ $env.PATH))
    hash: ($exported | to json --raw | hash sha256 | str substring 0..15)
    note: ""
  }
}

def on-path [note: string]: nothing -> record {
  { kind: "path", ref: null, env: {}, hash: "", note: $note }
}

# A reference starting with `.` is relative to the repository root. Nix reads a
# bare absolute path as git+file when it sits in a git work tree, copying only
# tracked files, and as path: otherwise, copying the whole directory.
def absolute-ref [given: string, root: string]: nothing -> string {
  if not ($given | str starts-with ".") { return $given }
  let parts = ($given | split row "#")
  let dir = ($root | path join ($parts | first) | path expand)
  [$dir] ++ ($parts | skip 1) | str join "#"
}

# In a jj repository without .git, that whole directory includes .jj/.
def warn-on-copy [given: string, ref: string]: nothing -> nothing {
  let dir = ($ref | split row "#" | first)
  if not (($dir | path join ".jj") | path exists) or (in-git-tree $dir) { return }
  warn ($"($given) is a path flake, so Nix copies all of ($dir), .jj/ included, each time it changes."
    + "\n  A devShell in a flake of its own, in a subdirectory such as ./nix#ci, copies only that.")
}

def in-git-tree [dir: string]: nothing -> bool {
  let parts = ($dir | path split)
  0..(($parts | length) - 1)
  | each { |i| $parts | first ($i + 1) | path join | path join ".git" }
  | any { |p| $p | path exists }
}

# The flake's own files are what can change the shell, and its lock pins the
# rest; --no-cache evaluates it again regardless.
def key [ref: string]: nothing -> string {
  let dir = ($ref | split row "#" | first)
  let files = (
    ["flake.nix" "flake.lock"]
    | each { |f| $dir | path join $f }
    | each { |f| if ($f | path exists) { open --raw $f | hash sha256 } else { "absent" } }
  )
  [$ref $nu.os-info.name $nu.os-info.arch ...$files] | str join "\n" | hash sha256 | str substring 0..15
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
  # Script mode sets FILE_PWD to jj-vet's own directory, and a child nu that
  # inherits it resolves relative paths, as nu-check does, from there. Nushell
  # refuses to hide it from 0.117 on, so children are given their own directory.
  let conversions = ($env.ENV_CONVERSIONS? | default {} | merge {
    FILE_PWD: { from_string: {|s| $s }, to_string: {|_| $cwd } }
  })
  let result = (with-env ($tc.env | merge { ENV_CONVERSIONS: $conversions }) {
    hide-env -i PROCESS_PATH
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
