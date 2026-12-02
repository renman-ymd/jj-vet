{
  runCommand,
  writeText,
  jj-vet,
  jujutsu,
  git,
  nushell,
}:

let
  policy = writeText "jj-vet.toml" ''
    [jj-vet]
    version = 1

    [checks.tree]
    command = ["true"]

    [checks.message]
    command = ["true"]
    input = "description"
  '';
in
# jj, git and nushell are named by store path to build the two repositories and
# are never put on PATH, so every run of jj-vet below has to find its own: that
# is what someone driving git, with no jj installed, depends on.
runCommand "jj-vet-smoke-test" { } ''
  export HOME=$TMPDIR/home
  export JJ_CONFIG=$TMPDIR/jj-config.toml
  export GIT_AUTHOR_NAME=smoke GIT_AUTHOR_EMAIL=smoke@jj-vet.invalid
  export GIT_COMMITTER_NAME=smoke GIT_COMMITTER_EMAIL=smoke@jj-vet.invalid
  mkdir -p $HOME
  printf '[user]\nname = "smoke"\nemail = "smoke@jj-vet.invalid"\n[git]\ncolocate = false\n' > $JJ_CONFIG

  echo "a jj repository, through the executable"
  mkdir $TMPDIR/with-jj && cd $TMPDIR/with-jj
  ${jujutsu}/bin/jj git init
  cp ${policy} jj-vet.toml
  ${jujutsu}/bin/jj describe -m "feat: policy"
  ${jj-vet}/bin/jj-vet vet

  echo "a git repository, through the hooks jj-vet writes and the executable"
  mkdir $TMPDIR/with-git && cd $TMPDIR/with-git
  ${git}/bin/git init --quiet -b main .
  cp ${policy} jj-vet.toml
  ${git}/bin/git add --all
  ${git}/bin/git commit --quiet -m "feat: policy"
  ${jj-vet}/bin/jj-vet install
  echo "feat: a message" > $TMPDIR/message
  .git/hooks/commit-msg $TMPDIR/message
  ${jj-vet}/bin/jj-vet vet

  echo "the same repository, through the nushell module"
  ${nushell}/bin/nu --no-config-file -c 'use ${jj-vet}/share/jj-vet; jj-vet checks --json' \
    | grep --quiet tree

  touch $out
''
