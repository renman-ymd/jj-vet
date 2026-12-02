# The one module that knows the shape of jj-vet.toml: where it lives, which
# keys it accepts, what each defaults to, and what a key implies for the others.
# Everything else reads the normalised record `read` returns.

use log.nu [warn]
use detect.nu
use version.nu [VERSION]

export const FILE = "jj-vet.toml"
export const FORMAT_KEYS = [command patterns enabled line-range-arg run-tool-if-zero-line-ranges]

const TOP_KEYS = [jj-vet filesets bootstrap format checks]
const META_KEYS = [version autodetect toolchain]
const CHECK_KEYS = [
  command stages scope input paths pass-files requires skip-if skip-reason enabled cache doc
  workspace
]

export def find [root: string]: nothing -> any {
  let file = ($root | path join $FILE)
  if ($file | path exists) { $file } else { null }
}

export def load [root: string]: nothing -> record {
  let file = (find $root)
  if $file == null { error make { msg: $"no ($FILE) in this repository" } }
  read $file
}

# A policy file anywhere, with no repository around it.
export def read [file: string]: nothing -> record {
  let raw = (open --raw $file)
  let doc = (try { $raw | from toml } catch { |e|
    error make { msg: $"($file) is not valid TOML: ($e.msg)" }
  })

  reject-unknown ($doc | columns) $TOP_KEYS $file "top level"

  let meta = ($doc | get -o jj-vet | default {})
  reject-unknown ($meta | columns) $META_KEYS $file "[jj-vet]"
  let version = ($meta | get -o version | default 1)
  if $version > 1 {
    warn $"($file) declares version ($version); this jj-vet understands 1"
  }
  let autodetect = ($meta | get -o autodetect | default false)
  let toolchain = ($meta | get -o toolchain)
  if $toolchain != null and (($toolchain | describe) != "string" or ($toolchain | str trim | is-empty)) {
    error make { msg: $"($file): [jj-vet] toolchain must be a flake reference to a devShell, e.g. \"./nix#ci\"" }
  }

  let declared = ($doc | get -o checks | default {})
  let source = (if ($declared | is-empty) and $autodetect {
    detect suggest ($file | path dirname)
  } else {
    $declared
  })

  let filesets = ($doc | get -o filesets | default {})
  let bootstrap = (normalize-bootstrap ($doc | get -o bootstrap) $file)
  {
    path: $file
    hash: ($raw | hash sha256 | str substring 0..15)
    version: $version
    autodetect: $autodetect
    toolchain: $toolchain
    filesets: $filesets
    bootstrap: $bootstrap
    format: (normalize-format ($doc | get -o format | default {}) $file)
    checks: (
      normalize-checks $source $file
      | each { |c| $c | insert identity (identity $c $filesets $bootstrap) }
    )
  }
}

# Whether a command runs under the nu running jj-vet.
export def runs-nu [command: any]: nothing -> bool {
  if ($command | describe) == "string" { return true }
  $command | first | str ends-with ".nu"
}

# What a cached pass depends on, apart from the commit: whatever would change
# the verdict if it changed. `doc`, `stages`, `enabled`, `requires` and the skip
# rules decide whether a check runs, never what it finds, so they are left out,
# and so is every fileset the check does not name.
def identity [c: record, filesets: record, bootstrap: any]: nothing -> string {
  {
    command: $c.command
    scope: $c.scope
    input: $c.input
    workspace: $c.workspace
    paths: $c.paths
    pass-files: $c.pass-files
    filesets: (referenced $c.paths $filesets)
    bootstrap: (if $c.workspace { null } else { $bootstrap })
    jj-vet: $VERSION
    nushell: (if (runs-nu $c.command) { version | get version } else { null })
  }
  | to json --raw
  | hash sha256
  | str substring 0..15
}

# The aliases some fileset expressions name, and those they name in turn.
# Matched by word, which can only include too many, never too few.
def referenced [paths: list<string>, filesets: record]: nothing -> record {
  mut found = {}
  mut todo = $paths
  while ($todo | is-not-empty) {
    let text = ($todo | str join " ")
    $todo = []
    for name in ($filesets | columns) {
      if ($name not-in $found) and ($text =~ ('\b' + $name + '\b')) {
        let body = ($filesets | get $name)
        $found = ($found | insert $name $body)
        $todo = ($todo | append $body)
      }
    }
  }
  $found
}

def normalize-bootstrap [table: any, file: string]: nothing -> any {
  if $table == null { return null }
  reject-unknown ($table | columns) [command fingerprint] $file "bootstrap"
  {
    command: (expect-command ($table | get -o command) $file "bootstrap")
    fingerprint: ($table | get -o fingerprint | default [])
  }
}

# Every key of FORMAT_KEYS is present, null where the policy leaves it out, so
# that rendering it into jj's config needs no list of its own.
def normalize-format [table: record, file: string]: nothing -> record {
  $table
  | columns
  | reduce --fold {} { |name, acc|
      let tool = ($table | get $name)
      reject-unknown ($tool | columns) $FORMAT_KEYS $file $"format.($name)"
      let patterns = ($tool | get -o patterns | default [])
      if ($patterns | is-empty) {
        error make { msg: $"($file): format.($name) has no patterns, so it would never run" }
      }
      $acc | insert $name {
        command: (expect-command ($tool | get -o command) $file $"format.($name)" --list-only)
        patterns: $patterns
        enabled: ($tool | get -o enabled | default true)
        line-range-arg: ($tool | get -o line-range-arg)
        run-tool-if-zero-line-ranges: ($tool | get -o run-tool-if-zero-line-ranges)
      }
    }
}

def normalize-checks [table: record, file: string]: nothing -> table {
  # reduce, not each: an error raised inside `each` reaches the caller as
  # "Eval block failed with pipeline input", with the reason buried under it.
  $table
  | columns
  | reduce --fold [] { |name, acc|
      let c = ($table | get $name)
      reject-unknown ($c | columns) $CHECK_KEYS $file $"checks.($name)"

      let input = ($c | get -o input | default "files")
      if $input not-in ["files" "description"] {
        error make { msg: $"($file): checks.($name).input must be \"files\" or \"description\"" }
      }

      # A description belongs to one commit, so the tip alone is not enough.
      let scope = ($c | get -o scope | default (if $input == "description" { "each" } else { "tip" }))
      if $scope not-in ["tip" "each"] {
        error make { msg: $"($file): checks.($name).scope must be \"tip\" or \"each\"" }
      }

      let skip_if = ($c | get -o skip-if)
      $acc | append {
        name: $name
        command: (expect-command ($c | get -o command) $file $"checks.($name)")
        stages: ($c | get -o stages | default ["push"])
        scope: $scope
        input: $input
        # Reading a description needs no checkout.
        workspace: ($c | get -o workspace | default ($input == "description"))
        paths: ($c | get -o paths | default [])
        pass-files: ($c | get -o pass-files | default true)
        requires: ($c | get -o requires | default [])
        skip-if: (if ($skip_if | is-empty) { null } else {
          expect-command $skip_if $file $"checks.($name).skip-if"
        })
        skip-reason: ($c | get -o skip-reason | default "skip-if matched")
        enabled: ($c | get -o enabled | default true)
        cache: ($c | get -o cache | default true)
        doc: ($c | get -o doc | default "")
      }
    }
}

# A string is Nushell code; a list is a program and its arguments. A formatter
# is jj's own `fix.tools` entry, which jj runs itself, so it stays a list.
def expect-command [value: any, file: string, where: string, --list-only]: nothing -> any {
  if $value == null {
    error make { msg: $"($file): ($where) has no command" }
  }
  let kind = ($value | describe)
  if $kind == "string" and not $list_only {
    if ($value | str trim | is-empty) {
      error make { msg: $"($file): ($where).command is empty" }
    }
    return $value
  }
  if not ($kind | str starts-with "list") {
    let expected = (if $list_only {
      "a list of strings, e.g. [\"prettier\", \"--stdin-filepath=$path\"]"
    } else {
      "Nushell code (a string), or a program and its arguments (a list of strings)"
    })
    error make { msg: $"($file): ($where).command must be ($expected)" }
  }
  if ($value | is-empty) {
    error make { msg: $"($file): ($where).command is empty" }
  }
  $value | each { |a| $a | into string }
}

def reject-unknown [got: list<string>, known: list<string>, file: string, where: string]: nothing -> nothing {
  let unknown = ($got | where { |k| $k not-in $known })
  if ($unknown | is-not-empty) {
    error make {
      msg: ($"($file): unknown key\(s) in ($where): ($unknown | str join ', ')"
        + $"\nknown keys: ($known | str join ', ')")
    }
  }
}
