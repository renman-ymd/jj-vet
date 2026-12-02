# Installing jj-vet

[jj-vet](../README.md) is a nushell module that is also a runnable script. There
is nothing to compile and nothing to add to `PATH` unless you want to.

Developed and tested against **jj 0.45.1** and **nushell 0.115.1**. It relies on
`jj run --ignore-changes` and `--passthrough`, which landed in jj 0.44, so 0.44
is the practical floor; the nushell floor has not been measured, but the code
uses raw strings, `def --wrapped` and `get -o`, none of which are ancient.

## Two ways in, one file

The root `mod.nu` is both the module and the script. `bin/jj-vet` is a symlink to
it, so both reach the same code:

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
| `checks.<system>` | the package, and a run of it in a jj and in a git repository |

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

## The git hooks

In a git repository `jj-vet install` writes `pre-push` and `commit-msg` instead,
into `.git/hooks` or wherever `core.hooksPath` points:

```bash
~/Scripts/jj-vet/bin/jj-vet install
```

Each hook names the nushell interpreter and jj-vet itself by absolute path,
because a hook inherits whatever environment spawned it and a GUI git client
usually has none of your `PATH`.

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

Add `--on-path` if `bin/jj-vet` is on your `PATH` and you would rather the alias
said `jj-vet` than an absolute path.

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
