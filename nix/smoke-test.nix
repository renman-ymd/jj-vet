{
  runCommand,
  writeText,
  jj-ci,
  jujutsu,
  git,
  nushell,
}:

let
  policy = writeText "jj-ci.toml" ''
    [jj-ci]
    version = 1

    [checks.tree]
    command = ["true"]

    [checks.message]
    command = ["true"]
    input = "description"
  '';
in
# jj, git and nushell are named by store path to build the two repositories and
# are never put on PATH, so every run of jj-ci below has to find its own: that
# is what someone driving git, with no jj installed, depends on.
runCommand "jj-ci-smoke-test" { } ''
  export HOME=$TMPDIR/home
  export JJ_CONFIG=$TMPDIR/jj-config.toml
  export GIT_AUTHOR_NAME=smoke GIT_AUTHOR_EMAIL=smoke@jj-ci.invalid
  export GIT_COMMITTER_NAME=smoke GIT_COMMITTER_EMAIL=smoke@jj-ci.invalid
  mkdir -p $HOME
  printf '[user]\nname = "smoke"\nemail = "smoke@jj-ci.invalid"\n[git]\ncolocate = false\n' > $JJ_CONFIG

  echo "a jj repository, through the executable"
  mkdir $TMPDIR/with-jj && cd $TMPDIR/with-jj
  ${jujutsu}/bin/jj git init
  cp ${policy} .jj-ci.toml
  ${jujutsu}/bin/jj describe -m "feat: policy"
  ${jj-ci}/bin/jj-ci ci

  echo "a git repository, through the hooks jj-ci writes and the executable"
  mkdir $TMPDIR/with-git && cd $TMPDIR/with-git
  ${git}/bin/git init --quiet -b main .
  cp ${policy} .jj-ci.toml
  ${git}/bin/git add --all
  ${git}/bin/git commit --quiet -m "feat: policy"
  ${jj-ci}/bin/jj-ci install
  echo "feat: a message" > $TMPDIR/message
  .git/hooks/commit-msg $TMPDIR/message
  ${jj-ci}/bin/jj-ci ci

  echo "the same repository, through the nushell module"
  ${nushell}/bin/nu --no-config-file -c 'use ${jj-ci}/share/jj-ci; jj-ci checks --json' \
    | grep --quiet tree

  touch $out
''
