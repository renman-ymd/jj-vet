# What every case is built out of: a sandbox that keeps the machine's real
# repositories and configuration out of reach, builders for the two kinds of
# repository under test, and assertions that name themselves.
#
# Nothing here knows what is being asserted. The cases do.

const ENTRY = path self "../mod.nu"

const NAME = "jj-vet tests"
const EMAIL = "tests@jj-vet.invalid"

# --- the sandbox ------------------------------------------------------------

# One directory per run, holding a HOME nothing else writes to, the jj and git
# configuration every child process will read, and a work/ under which each
# case gets a directory of its own.
export def sandbox []: nothing -> record {
  let root = (
    $nu.temp-dir | path expand | path join $"jj-vet-tests-(random chars --length 8)"
  )
  let home = ($root | path join "home")
  let config = ($root | path join "jj-config.toml")

  mkdir ($home | path join ".config")
  mkdir ($root | path join "work")

  # git.colocate is jj 0.45's doing: `jj git init` colocates by default there
  # and did not before, so the shape of a plain `jj git init` has to be asked
  # for rather than assumed. Older jj ignores the key and already behaves this
  # way; jj-repo below asserts the outcome either way.
  ([
    "[user]"
    $'name = "($NAME)"'
    $'email = "($EMAIL)"'
    ""
    "[git]"
    "colocate = false"
  ] | str join "\n") | save --force --raw $config

  ([
    "[user]"
    $"\tname = ($NAME)"
    $"\temail = ($EMAIL)"
    "[init]"
    "\tdefaultBranch = main"
  ] | str join "\n") | save --force --raw ($home | path join ".gitconfig")

  { root: $root, home: $home, config: $config, work: ($root | path join "work") }
}

# Every child process in the suite inherits this, so nothing reaches the
# user's own HOME, jj configuration or git configuration.
export def sandbox-env [box: record]: nothing -> record {
  {
    HOME: $box.home
    XDG_CONFIG_HOME: ($box.home | path join ".config")
    XDG_CACHE_HOME: ($box.home | path join ".cache")
    XDG_DATA_HOME: ($box.home | path join ".local" "share")
    XDG_STATE_HOME: ($box.home | path join ".local" "state")

    JJ_CONFIG: $box.config
    JJ_USER: $NAME
    JJ_EMAIL: $EMAIL

    GIT_CONFIG_GLOBAL: ($box.home | path join ".gitconfig")
    GIT_CONFIG_SYSTEM: "/dev/null"
    GIT_CONFIG_NOSYSTEM: "1"
    GIT_AUTHOR_NAME: $NAME
    GIT_AUTHOR_EMAIL: $EMAIL
    GIT_COMMITTER_NAME: $NAME
    GIT_COMMITTER_EMAIL: $EMAIL
    GIT_TERMINAL_PROMPT: "0"

    JJ_VET_VCS: ""
  }
}

# --- running jj-vet ----------------------------------------------------------

# The interpreter running the suite, by absolute path: the same spelling
# `jj-vet install` writes into a hook, so the suite and the hooks exercise one
# entry point.
export def self-cmd []: nothing -> list<string> {
  [$nu.current-exe "--no-config-file" ($ENTRY | path expand)]
}

export def jj-vet [dir: string, args: list<string>]: nothing -> record {
  cd $dir
  let cmd = (self-cmd)
  let r = (^($cmd | first) ...($cmd | skip 1) ...$args | complete)
  { code: $r.exit_code, out: (($r.stdout + $r.stderr) | plain) }
}

# jj-vet colours its output whether or not anything is watching, so every
# assertion against its text reads the uncoloured form.
export def plain []: string -> string {
  $in | ansi strip
}

# --- git ---------------------------------------------------------------------

# Named away from `git` so that nothing in a case file can reach the external
# command by accident, and so that nothing shadows it either.
export def git-run [dir: string, args: list<string>]: nothing -> record {
  let r = (^git -C $dir ...$args | complete)
  { code: $r.exit_code, out: (($r.stdout + $r.stderr) | plain), stdout: ($r.stdout | str trim) }
}

# For the setup steps, where a git command failing means the case never got as
# far as what it meant to test.
export def git-ok [dir: string, args: list<string>]: nothing -> string {
  let r = (git-run $dir $args)
  if $r.code != 0 {
    error make --unspanned { msg: $"setup: git ($args | str join ' ') failed in ($dir):\n($r.out)" }
  }
  $r.stdout
}

export def git-repo [dir: string]: nothing -> string {
  mkdir $dir
  git-ok $dir [init --quiet -b main .]
  $dir
}

export def bare-remote [path: string]: nothing -> string {
  mkdir ($path | path dirname)
  git-ok ($path | path dirname) [init --quiet --bare -b main $path]
  $path
}

# --no-verify throughout: a commit made while building a case is scaffolding,
# and the hooks under test would otherwise judge it.
export def git-commit [dir: string, message: string, files: record = {}]: nothing -> string {
  write-files $dir $files
  git-ok $dir [add --all]
  git-ok $dir [commit --no-verify --quiet --allow-empty -m $message]
  git-ok $dir [rev-parse HEAD]
}

export def write-files [dir: string, files: record]: nothing -> nothing {
  for name in ($files | columns) {
    let target = ($dir | path join $name)
    mkdir ($target | path dirname)
    ($files | get $name) | save --force --raw $target
  }
}

export def make-executable [dir: string, name: string]: nothing -> nothing {
  ^chmod +x ($dir | path join $name)
}

# git records a symlink as a mode and a target rather than as a file, and what
# a check is handed on the far side of a copy is a different question for a
# symlink than for anything else. jj-vet's own `bin/jj-vet` is one.
export def write-symlink [dir: string, link: string, target: string]: nothing -> nothing {
  let at = ($dir | path join $link)
  mkdir ($at | path dirname)
  if ($at | path exists) { rm --force $at }
  ^ln -s $target $at
}

export def remote-sha [remote: string, ref: string]: nothing -> string {
  let r = (git-run $remote [rev-parse --verify --quiet $ref])
  if $r.code != 0 { "" } else { $r.stdout }
}

# --- jj ----------------------------------------------------------------------

export def jj-run [dir: string, args: list<string>]: nothing -> record {
  cd $dir
  let r = (^jj ...$args | complete)
  { code: $r.exit_code, out: (($r.stdout + $r.stderr) | plain), stdout: ($r.stdout | str trim) }
}

export def jj-ok [dir: string, args: list<string>]: nothing -> string {
  let r = (jj-run $dir $args)
  if $r.code != 0 {
    error make --unspanned { msg: $"setup: jj ($args | str join ' ') failed in ($dir):\n($r.out)" }
  }
  $r.stdout
}

# `jj git init` creates the repository but not the directory above it.
export def jj-repo [dir: string]: nothing -> string {
  mkdir $dir
  jj-ok $dir [git init]
  if (($dir | path join ".git") | path exists) {
    error make --unspanned {
      msg: ("setup: `jj git init` produced a colocated repository, and these cases are about "
        + "the plain one. The sandbox sets git.colocate = false; this jj did not honour it.")
    }
  }
  $dir
}

export def jj-colocated [dir: string]: nothing -> string {
  mkdir $dir
  jj-ok $dir [git init --colocate]
  if not (($dir | path join ".git") | path exists) {
    error make --unspanned { msg: "setup: `jj git init --colocate` left no .git behind" }
  }
  $dir
}

export def commit-of [dir: string, revset: string]: nothing -> string {
  jj-ok $dir [log --no-pager --no-graph --ignore-working-copy -r $revset -T "commit_id"]
}

# Concatenated because `(` opens an interpolation in $"…".
export def bookmark-sha [dir: string, name: string]: nothing -> string {
  commit-of $dir ('bookmarks(exact:"' + $name + '")')
}

export def described [text: string]: nothing -> string {
  'description(substring:"' + $text + '")'
}

# A jj repository whose first commit holds the policy and already has its
# description, which is where a case about the policy itself starts.
export def jj-policy-repo [dir: string, body: string]: nothing -> string {
  let work = (jj-repo $dir)
  policy $work $body
  jj-ok $work [describe -m "feat: policy"]
  $work
}

# --- policies ---------------------------------------------------------------

export def policy [dir: string, body: string]: nothing -> nothing {
  (($body | str trim) + "\n") | save --force --raw ($dir | path join "jj-vet.toml")
}

export def header []: nothing -> string {
  "[jj-vet]\nversion = 1\n"
}

# Appends every description it is handed, so a case can assert exactly which
# revisions were examined. Never cached: a cache hit would record nothing, and
# the absence of a line is what most of these cases are reading.
export def recorder [log: string]: nothing -> string {
  r#'
[checks.record]
command = ["sh", "-c", "cat >> @LOG@; echo >> @LOG@"]
input = "description"
cache = false
stages = ["push", "ci"]
'#
  | str replace --all "@LOG@" $log
}

export def recorded [log: string]: nothing -> list<string> {
  if not ($log | path exists) { return [] }
  open --raw $log | lines | where { |l| ($l | str trim) != "" }
}

# Between the steps of a case: what was recorded up to here was setup, and the
# next step is the one being read.
export def forget [log: string]: nothing -> nothing {
  if ($log | path exists) { rm --force $log }
}

# Keeps one message verbatim, newlines and all, for the case that asks what the
# commit-msg hook handed the check.
export def capture [log: string]: nothing -> string {
  r#'
[checks.capture]
command = ["sh", "-c", "cat > @LOG@"]
input = "description"
cache = false
stages = ["push"]
'#
  | str replace --all "@LOG@" $log
}

# The trailing newline is nushell's, not the message's: piping a string to an
# external command adds one.
export def captured [log: string]: nothing -> string {
  if not ($log | path exists) { "" } else { open --raw $log | str trim --right --char "\n" }
}

# A conventional-commits subject, near enough for a test: the verdict is
# decided in END so that an empty message fails rather than never running.
export def subject-gate []: nothing -> string {
  r#'
[checks.subject]
command = ["awk", 'NR==1 { ok = ($0 ~ /^feat: ./) } END { exit !ok }']
input = "description"
cache = false
stages = ["push"]
'#
}

export def passing-check []: nothing -> string {
  r#'
[checks.fine]
command = ["true"]
cache = false
stages = ["push", "ci"]
'#
}

export def failing-check []: nothing -> string {
  r#'
[checks.broken]
command = ["false"]
cache = false
stages = ["push", "ci"]
'#
}

# Leaves one line per run, and reads nothing: an ordinary check over files, so
# it goes through the isolated copy and the cache the way a real one does.
# `extra` is whatever keys the case is about.
export def counter [name: string, log: string, extra: string = ""]: nothing -> string {
  r#'
[checks.@NAME@]
command = ["sh", "-c", "echo ran >> @LOG@"]
stages = ["push", "ci"]
@EXTRA@
'#
  | str replace --all "@NAME@" $name
  | str replace --all "@LOG@" $log
  | str replace --all "@EXTRA@" $extra
}

export def runs [log: string]: nothing -> int {
  recorded $log | length
}

# Enough of a [format.*] section for the commands that only ask whether one is
# declared. Nothing here ever runs it: `jj fix` replaces a file with what the
# tool writes, and a tool that writes nothing empties it.
export def formatter []: nothing -> string {
  r#'
[format.tidy]
command = ["true"]
patterns = ["glob:'**/*.txt'"]
'#
}

# Lists the files of the copy it runs in. An isolated check that globs for its
# inputs passes on an empty tree without examining anything, so what this
# records is the difference between a gate and the appearance of one.
export def tree-check [log: string]: nothing -> string {
  r#'
[checks.tree]
command = ["sh", "-c", "find . -name '*.txt' | sort >> @LOG@"]
pass-files = false
cache = false
stages = ["push"]
'#
  | str replace --all "@LOG@" $log
}

# Counts its inputs before using them, which is the difference between a gate
# and the appearance of one: handed an empty tree, a check that globs for its
# inputs finds nothing, does nothing and exits 0.
export def inputs-check []: nothing -> string {
  r#'
[checks.inputs]
command = ["sh", "-c", "test \"$(find . -name '*.txt' | wc -l)\" -gt 0"]
pass-files = false
cache = false
stages = ["push"]
'#
}

# Names its inputs instead of globbing for them, including a symlink that has
# to arrive as a symlink and still be executable.
export def concrete-check []: nothing -> string {
  r#'
[checks.concrete]
command = ["sh", "-c", "test -f tool.sh && test -x tool.sh && test -L bin/tool && test -x bin/tool"]
pass-files = false
cache = false
stages = ["push"]
'#
}

# Records where it ran. With workspace = true that has to be the real working
# tree, which under git is a git repository with an index — the whole reason a
# hook runner can be driven from there.
export def workspace-check [log: string]: nothing -> string {
  r#'
[checks.inside]
command = ["sh", "-c", "git rev-parse --show-toplevel >> @LOG@"]
workspace = true
pass-files = false
cache = false
stages = ["push"]
'#
  | str replace --all "@LOG@" $log
}

# Records the file list it was handed, one per line, so a case can assert what
# a fileset matched.
export def files-check [log: string, fileset: string]: nothing -> string {
  r#'
[filesets]
WATCHED = '@FILESET@'

[checks.files]
command = ["sh", "-c", "for f in \"$@\"; do echo \"$f\" >> @LOG@; done", "files-check"]
paths = ["WATCHED"]
cache = false
stages = ["ci"]
'#
  | str replace --all "@LOG@" $log
  | str replace --all "@FILESET@" $fileset
}

# --- the hooks on disk ------------------------------------------------------

export def hook-path [work: string, name: string]: nothing -> string {
  $work | path join ".git" "hooks" $name
}

# What a Nix update does to a hook: the interpreter it was installed with is no
# longer where it was. Raises if there is no such line to break, so that a
# change to the hook's shape fails here rather than passing vacuously.
export def stale-interpreter [hook: string]: nothing -> nothing {
  let body = (open --raw $hook)
  let broken = ($body | str replace --regex "(?m)^nu='[^']*'$" "nu='/nonexistent/bin/nu'")
  if $broken == $body {
    error make --unspanned {
      msg: $"setup: found no interpreter line to break in ($hook):\n($body)"
    }
  }
  $broken | save --force --raw $hook
}

# --- reading what jj-vet reported --------------------------------------------

# `jj-vet doctor` lays its report out as a padded key and a value. Read by key
# rather than matched as text, so the padding is free to change.
export def doctor-field [out: string, key: string]: nothing -> string {
  $out
  | lines
  | each { |l| $l | str trim }
  | where { |l| $l | str starts-with ($key + " ") }
  | get -o 0
  | default ""
  | str replace $key ""
  | str trim
}

# The line jj-vet printed about one check: a change id, the check's name, a mark
# and how long it took. Empty when the check never reported at all.
export def verdict-of [out: string, check: string]: nothing -> string {
  $out
  | lines
  | each { |l| $l | str trim }
  | where { |l| ($l | split row --regex '\s+' | get -o 1) == $check }
  | get -o 0
  | default ""
}

# --- assertions -------------------------------------------------------------

export def assert [ok: bool, what: string]: nothing -> nothing {
  if $ok { noted $what } else { broke $what "" }
}

export def assert-eq [actual: any, expected: any, what: string]: nothing -> nothing {
  if $actual == $expected {
    noted $what
  } else {
    broke $what $"expected: ($expected | to nuon)\n  actual:   ($actual | to nuon)"
  }
}

export def assert-in [needle: string, haystack: string, what: string]: nothing -> nothing {
  if ($haystack | str contains $needle) {
    noted $what
  } else {
    broke $what $"expected to find: ($needle)\nin:\n($haystack | indent)"
  }
}

export def assert-not-in [needle: string, haystack: string, what: string]: nothing -> nothing {
  if not ($haystack | str contains $needle) {
    noted $what
  } else {
    broke $what $"expected not to find: ($needle)\nin:\n($haystack | indent)"
  }
}

export def assert-ok [r: record, what: string]: nothing -> nothing {
  if $r.code == 0 { noted $what } else { broke $what $"exit ($r.code):\n($r.out | indent)" }
}

export def assert-fails [r: record, what: string]: nothing -> nothing {
  if $r.code != 0 { noted $what } else { broke $what $"expected a nonzero exit, got 0:\n($r.out | indent)" }
}

export def assert-exists [p: string, what: string]: nothing -> nothing {
  assert ($p | path exists) $what
}

export def assert-absent [p: string, what: string]: nothing -> nothing {
  assert (not ($p | path exists)) $what
}

def noted [what: string]: nothing -> nothing {
  if ($env | get -o JJ_VET_TEST_VERBOSE) == "1" {
    print $"      (ansi dark_gray)· ($what)(ansi reset)"
  }
}

def broke [what: string, detail: string] {
  error make --unspanned {
    msg: ($what + (if ($detail | is-empty) { "" } else { "\n" + $detail }))
  }
}

def indent []: string -> string {
  $in | lines | each { |l| "  " + $l } | str join "\n"
}
