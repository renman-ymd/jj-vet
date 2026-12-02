# Installing jj-vet

[jj-vet](../README.md) is a nushell module that is also a runnable script. There
is nothing to compile and nothing to add to `PATH` unless you want to.

It needs **jj 0.44** or later, for `jj run --ignore-changes` and
`--passthrough`, and **nushell 0.115** or later: the latest Nushell release and
the two minors before it, a window that moves as Nushell releases, since jj-vet
and every policy's Nushell code run on the same `nu`. jj-vet refuses an older
one as it starts. CI runs it on Linux, macOS and Windows, each on x64 and arm64,
across both ranges.

## Two ways in, one file

The root `mod.nu` is both the module and the script. `bin/jj-vet` is a symlink to
it, for adding to `PATH` by hand on Linux and macOS; nothing jj-vet writes uses
it. The aliases, the hooks and the GitHub action all run `nu mod.nu` directly:

```nushell
use ~/Scripts/jj-vet   # jj-vet vet, jj-vet push, … with native help and completion
```

```bash
~/Scripts/jj-vet/bin/jj-vet vet # the same commands as a script
```

Add the `use` line to your nushell config and `jj-vet <TAB>` completes on its
own, with real signatures — nushell knows the module. The jj aliases below go
through jj rather than through nushell, so they still want the generated
`extern` file.

The command prefix is the **directory's basename**: clone this somewhere called
`jj-vet` or your commands will be named after wherever you put it. `use <dir> as
jj-vet` does not help — `as` renames an export, not a module.

One consequence of the `use` line worth knowing: from then on a syntax error in
jj-vet is a syntax error in your shell startup, not just a broken jj-vet. The
`parse` and `load` checks in this repository's own `jj-vet.toml` exist partly
for that.

## On Windows

There is no package yet: clone or download this repository, then start it with
Nushell, which is how everything jj-vet writes starts it too:

```nushell
nu ~\jj-vet\mod.nu install --write   # the jj aliases, as nu.exe running mod.nu
nu ~\jj-vet\mod.nu install           # in a git repository: the two hooks
```

Neither needs `sh`, a symlink or an executable bit. The git hooks are Nushell
scripts there, and Git for Windows starts them with the `nu.exe` it finds on its
own `PATH`, so **`nu` has to be on `PATH`** for the hooks to run; `install`
refuses to write them otherwise, since being able to start jj-vet proves
nothing about the `PATH` a git client runs with. `use ~\jj-vet` works as on
any other system.

The `bin/jj-vet` symlink is the one thing that differs, and nothing uses it.
jj creates a real symlink on Windows only with Developer Mode on; without it,
jj writes `bin/jj-vet` as a short text file holding `../mod.nu`, says nothing,
and `jj st` shows it as unchanged. A symlink in your own repository fares the
same, in your working copy and in the copies `jj run` checks out, so a check
that follows one should not expect it on a machine without Developer Mode.

## With Nix

The repository is a flake, built for `x86_64-linux`, `aarch64-linux` and
`aarch64-darwin`:

```bash
nix run github:renman-ymd/jj-vet -- doctor
```

| Output | |
| --- | --- |
| `packages.<system>.default` | `bin/jj-vet`, and the nushell module in `share/jj-vet` |
| `overlays.default` | `pkgs.jj-vet`, built against the jj and git of the nixpkgs it is applied to |
| `homeModules.default` | a home-manager module, `programs.jj-vet` |
| `devShells.<system>.ci` | what this repository's own checks need: its policy's `toolchain` |
| `checks.<system>` | the package, and the whole regression suite run against it, one check per group |

The package brings its own jj and git. Every call jj-vet makes names them by
store path, so the executable, the nushell module and a git hook all work with
neither installed — which is the ordinary case for someone driving git, who has
no reason to have jj on `PATH`. The executable also puts both first on `PATH`,
so the checks it runs see the same two.

**Which jj that is matters if you drive jj yourself.** `packages.default` runs
the one this flake's lock file names, and a newer jj writes an operation log an
older one cannot read. Take the overlay, which uses the jj of your own nixpkgs,
or name yours:

```nix
jj-vet.override { jujutsu = pkgs.jujutsu; }
```

The nushell module is the `share/jj-vet` directory of the package, and the `use`
line from above becomes:

```nix
programs.nushell.extraConfig = "use ${pkgs.jj-vet}/share/jj-vet";
```

### The home-manager module

```nix
{
  imports = [ inputs.jj-vet.homeModules.default ];
  programs.jj-vet.enable = true;
}
```

That installs the package, built against `programs.jujutsu.package` and
`programs.git.package`, so jj-vet runs the jj and the git you already have. What
else it does depends on which of the two you drive:

| Option | Default | |
| --- | --- | --- |
| `jujutsu.enable` | `programs.jujutsu.enable` | adds the `vet` and `push` [aliases](#the-jj-aliases) to jj's configuration |
| `jujutsu.enableNushellCompletions` | `true` | generates and sources the [completions](#nushell-completions) for those two aliases |
| `enableNushellIntegration` | `home.shell.enableNushellIntegration` | adds the `use` line, for `jj-vet …` as native commands |

There is no switch for git, because there is nothing to write on its behalf: the
gate is a pair of hooks inside each repository, and home-manager could only
install hooks for every repository at once, through `core.hooksPath`, which
would silence the ones a repository already has. Run `jj-vet install` in the
repositories you want gated, as [below](#the-git-hooks).

### Your policy as flake checks

If you already run `nix flake check`, the flake export turns a stage of your
`jj-vet.toml` into flake checks, so the list is not written twice:

```nix
{
  inputs.jj-vet.url = "github:renman-ymd/jj-vet";

  outputs = { self, nixpkgs, jj-vet }: {
    checks.x86_64-linux = jj-vet.lib.checks {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      src = jj-vet.lib.source ./.;                    # your source, without .jj and .git
      toolchain = self.devShells.x86_64-linux.ci;     # the devShell your policy names, if any
      # stage = "ci"; exclude = [ "slow" ]; setup = "ln -s ${deps} node_modules";
    };
  };
}
```

Each check of the stage becomes a derivation that runs it with jj-vet itself,
`--here --strict`, over the whole source: `paths` is matched against every file,
since a build has no parent to compare with, and a skip fails. Description
checks are left out, since a build has no commit message, and `[bootstrap]`
never runs, since a Linux build has no network: pass what it would fetch through
`setup` instead, built by Nix. The devShell's packages are on each build's
`PATH`.

The policy is read by jj-vet, through import from derivation, so the defaults
are jj-vet's own rather than a second copy of them in Nix. That has a cost:
evaluating the checks builds jj-vet and reads the policy first, evaluating
another system's checks needs a builder for that system, and a Nix with
`allow-import-from-derivation = false` cannot use it at all.

## The git hooks

In a git repository `jj-vet install` writes `pre-push` and `commit-msg` instead,
into `.git/hooks` or wherever `core.hooksPath` points:

```bash
~/Scripts/jj-vet/bin/jj-vet install
```

Each hook names the nushell interpreter and jj-vet itself by absolute path,
because a hook inherits whatever environment spawned it and a GUI git client
usually has none of your `PATH`. On Linux and macOS the hooks are `sh`; on
Windows they are Nushell, as [git.md](./git.md) explains.

**Re-run the command whenever either path moves.** Under Nix that is every
update of nushell, since its store path changes; it is also what happens if you
move jj-vet itself. Re-running rewrites both paths in place and reports
`refreshed` rather than `wrote`. A hook jj-vet wrote is always overwritten; one
it did not write is never touched — the lines to add are printed instead, so a
repository already running husky or lefthook stays yours to wire up.

A hook whose paths have moved is not silently dead. It falls back to whatever
`nu` is on `PATH`, so in a terminal the gate keeps working, and when there is
no `nu` either it exits nonzero saying to run `jj-vet install` again rather than
leaving you a bare `No such file or directory`. `jj-vet doctor` names the moved
path, so it is worth a glance after a rebuild.

What the two hooks check, and what else differs under git, is
[git.md](./git.md).

## The jj aliases

Two jj aliases gate `jj push`. jj refuses to load command aliases from
`--config`, `--config-file` or `-R` — they must be in a real config file — and
the user-level one is what makes them available in every repository:

```bash
~/Scripts/jj-vet/bin/jj-vet install
```

That prints the block for `~/.config/jj/config.toml` and, below it, the
home-manager equivalent. Nothing is written: on a machine where that file is
generated by a dotfile manager, writing to it either fails or is reverted on
the next rebuild. Use `--write` only if you maintain the file by hand.

Each alias runs `nu`, by absolute path, on `mod.nu`, so it needs no symlink or
shebang and works the same on Windows. Add `--on-path` if a `jj-vet` command is
on your `PATH` (the Nix package puts one there) and you would rather the alias
said `jj-vet` than name the paths.

## Nushell completions

This is for the **`jj vet` / `jj push` aliases only** — `jj-vet …` as a module
needs nothing, since nushell has the real signatures.

Nushell sees `jj` as one external binary, so `jj vet --<TAB>` completes nothing
and `jj vet --help` prints *jj's* help. An `extern` declaration for the two-word
command fixes both. The command returns the module rather than printing it, so
it pipes:

```nushell
jj-vet completions nushell | save -f ~/.config/nushell/completions/jj-vet.nu
# then, in your config: source ~/.config/nushell/completions/jj-vet.nu
```

`jj util completion nushell` overwrites one file and cannot know about aliases,
so this is a second file beside it. `jj-vet install` prints a home-manager
activation snippet that regenerates it on every switch, the way jj's own
completions are generated.

Only nushell is shipped. The flags are documented in
[commands.md](./commands.md); another shell is a short script away.
