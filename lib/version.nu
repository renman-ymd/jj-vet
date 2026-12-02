use tools.nu [JJ]

export const VERSION = "2.0.0"

# The latest Nushell release and the two minors before it: moved forward as
# Nushell releases, since it promises nothing between minors.
export const NUSHELL_FLOOR = [0 115 0]

# The first jj with `jj run --ignore-changes` and `--passthrough`.
export const JJ_FLOOR = [0 44 0]

export def require-nushell []: nothing -> nothing {
  let have = (version)
  if (older [$have.major $have.minor $have.patch] $NUSHELL_FLOOR) {
    error make --unspanned {
      msg: $"jj-vet needs nushell ($NUSHELL_FLOOR | str join '.') or later, and this is ($have.version)"
    }
  }
}

export def require-jj []: nothing -> nothing {
  let floor = ($JJ_FLOOR | str join ".")
  let text = (try { ^$JJ --version | str trim } catch { "" })
  let found = ($text | parse --regex '(\d+)\.(\d+)\.(\d+)' | get -o 0)
  if $found == null {
    error make --unspanned { msg: $"jj-vet needs jj ($floor) or later, and could not run ($JJ) --version" }
  }
  let have = ([$found.capture0 $found.capture1 $found.capture2] | into int)
  if (older $have $JJ_FLOOR) {
    error make --unspanned { msg: $"jj-vet needs jj ($floor) or later, and this is ($text)" }
  }
}

def older [a: list<int>, b: list<int>]: nothing -> bool {
  for i in 0..2 {
    if ($a | get $i) != ($b | get $i) { return (($a | get $i) < ($b | get $i)) }
  }
  false
}
