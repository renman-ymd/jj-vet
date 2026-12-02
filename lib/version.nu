export const VERSION = "2.0.0"

# The latest Nushell release and the two minors before it: moved forward as
# Nushell releases, since it promises nothing between minors.
export const NUSHELL_FLOOR = [0 115 0]

export def require-nushell []: nothing -> nothing {
  let have = (version)
  if (older [$have.major $have.minor $have.patch] $NUSHELL_FLOOR) {
    error make --unspanned {
      msg: $"jj-vet needs nushell ($NUSHELL_FLOOR | str join '.') or later, and this is ($have.version)"
    }
  }
}

def older [a: list<int>, b: list<int>]: nothing -> bool {
  for i in 0..2 {
    if ($a | get $i) != ($b | get $i) { return (($a | get $i) < ($b | get $i)) }
  }
  false
}
