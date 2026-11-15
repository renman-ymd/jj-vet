{
  lib,
  stdenvNoCC,
  makeWrapper,
  nushell,
  jujutsu,
  git,
  version,
}:

assert lib.assertMsg (lib.versionAtLeast jujutsu.version "0.44.0")
  "jj-ci needs jj 0.44 or later for `jj run`, and was given ${jujutsu.version}";

let
  jj = lib.getExe' jujutsu "jj";
  gitExe = lib.getExe' git "git";
in
stdenvNoCC.mkDerivation {
  pname = "jj-ci";
  inherit version;

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../mod.nu
      ../bin
      ../commands
      ../lib
    ];
  };

  strictDeps = true;
  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [ nushell ];

  # jj-ci is reached three ways, and only the executable goes through a
  # wrapper: a git hook and the nushell module both run mod.nu directly, in
  # whatever PATH they are handed. Someone driving git has no jj on theirs, so
  # the calls themselves name the store paths.
  postPatch = ''
    substituteInPlace lib/*.nu commands/*.nu \
      --replace-quiet '^jj ' '^${jj} ' \
      --replace-quiet '^git ' '^${gitExe} '

    if grep --recursive --line-number --extended-regexp '\^(jj|git)\b' mod.nu lib commands; then
      echo "jj-ci: the calls above would still be looked up on PATH" >&2
      exit 1
    fi
  '';

  dontConfigure = true;
  dontBuild = true;

  # The directory is the nushell module, and its basename is the prefix of
  # every command in it.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/jj-ci
    cp -R mod.nu bin commands lib $out/share/jj-ci/

    makeWrapper $out/share/jj-ci/bin/jj-ci $out/bin/jj-ci \
      --prefix PATH : ${
        lib.makeBinPath [
          jujutsu
          git
        ]
      }

    runHook postInstall
  '';

  meta = {
    description = "Pre-push gate and on-demand CI runner for jj and git repositories";
    homepage = "https://github.com/renman-ymd/jj-ci";
    license = lib.licenses.mit;
    mainProgram = "jj-ci";
    platforms = lib.platforms.linux ++ [ "aarch64-darwin" ];
  };
}
