use log.nu [info, warn]
use jj.nu
use legacy.nu
use policy.nu [FORMAT_KEYS]
use tools.nu [JJ]

const BEGIN = "# >>> jj-vet managed — generated from jj-vet.toml >>>"
const END = "# <<< jj-vet managed <<<"

export def block [cfg: record]: nothing -> string {
  let aliases = (
    $cfg.filesets
    | columns
    | each { |name| $"fileset-aliases.($name) = (toml-str ($cfg.filesets | get $name))" }
  )
  let tools = (
    $cfg.format
    | columns
    | each { |name|
        let t = ($cfg.format | get $name)
        $FORMAT_KEYS
        | where { |key| ($t | get $key) != null }
        | each { |key| $"fix.tools.($name).($key) = (toml-value ($t | get $key))" }
      }
    | flatten
  )

  ([
    $BEGIN
    $"# source hash: ($cfg.hash) — edit ($cfg.path | path basename), not this file."
    ...$aliases
    ...$tools
    $END
  ] | str join "\n")
}

export def ensure [cfg: record]: nothing -> bool {
  let wanted = (block $cfg)
  let dest = (jj repo-config-path)
  let current = (if ($dest | path exists) { open --raw $dest } else { "" })
  if ($current | str contains $legacy.BLOCK_BEGIN) {
    error make { msg: (legacy block-message $dest) }
  }

  let existing = (extract $current)
  if $existing == $wanted { return false }

  # A table header outside our block would collide with the keys we write.
  let outside = (strip $current)
  if ($outside =~ '(?m)^\s*\[\s*(fix\.tools|fileset-aliases)') {
    error make {
      msg: ($"($dest) already declares [fix.tools] or [fileset-aliases] outside the jj-vet block."
        + $"\nMove those declarations into ($cfg.path | path basename), or delete them, then run again.")
    }
  }

  # The block goes first: a dotted key belongs to whatever [table] header
  # precedes it, so after someone's `[revset-aliases]` these would be read as
  # `revset-aliases.fix.tools.…` — valid TOML, silently the wrong setting.
  let body = (if ($outside | str trim | is-empty) { "" } else { "\n" + ($outside | str trim) + "\n" })
  let next = $wanted + "\n" + $body

  if ($dest | path exists) { cp $dest $"($dest).jj-vet.bak" }
  mkdir ($dest | path dirname)
  $next | save --force --raw $dest

  # A config jj cannot parse would break every later command.
  let probe = (^$JJ --ignore-working-copy config list --repo | complete)
  if $probe.exit_code != 0 {
    if ($"($dest).jj-vet.bak" | path exists) { cp $"($dest).jj-vet.bak" $dest } else { rm -f $dest }
    error make { msg: $"jj refused the configuration rendered from jj-vet.toml, so the previous one is back in place:\n($probe.stderr | str trim)" }
  }

  if $existing == null {
    info $"installed jj-vet block in ($dest)"
  } else {
    info $"refreshed jj-vet block in ($dest) \(jj-vet.toml changed)"
  }
  true
}

export def remove []: nothing -> bool {
  let dest = (jj repo-config-path)
  if not ($dest | path exists) { return false }
  let current = (open --raw $dest)
  if (extract $current) == null { return false }
  cp $dest $"($dest).jj-vet.bak"
  (strip $current | str trim) + "\n" | save --force --raw $dest
  true
}

def extract [text: string]: nothing -> any {
  let start = ($text | str index-of $BEGIN)
  if $start < 0 { return null }
  let end = ($text | str index-of $END)
  if $end < 0 { return null }
  $text | str substring $start..($end + ($END | str length) - 1)
}

def strip [text: string]: nothing -> string {
  let found = (extract $text)
  if $found == null { return $text }
  $text | str replace $found ""
}

def toml-str [value: string]: nothing -> string {
  let escaped = (
    $value
    | str replace --all "\\" "\\\\"
    | str replace --all '"' '\"'
    | str replace --all "\n" "\\n"
    | str replace --all "\t" "\\t"
  )
  $'"($escaped)"'
}

def toml-value [value: any]: nothing -> string {
  match ($value | describe) {
    "bool" => (if $value { "true" } else { "false" })
    "string" => (toml-str $value)
    _ => $"[($value | each { |v| toml-str $v } | str join ', ')]"
  }
}
