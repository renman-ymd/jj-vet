# The commands that run no check: writing a policy, listing one, and wiring
# jj-vet into jj. What these assert is docs/how-to/jj-aliases.md and the
# sections of docs/reference/commands.md from `jj-vet checks` on.

const HERE = path self "."
use $"($HERE)/harness.nu" *

export def setup-cases []: nothing -> list<record> {
  [
    {
      name: "init writes a policy that loads, and will not replace one"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        let dest = ($work | path join "jj-vet.toml")

        assert-ok (jj-vet $work [init]) "init passes"
        assert-exists $dest "and wrote the policy"
        (assert-eq (listed $work "push") ["build"]
          "which loads, and holds the one check the skeleton leaves uncommented")

        "# mine\n" + (header) | save --force --raw $dest
        let second = (jj-vet $work [init])
        assert-fails $second "a second init refuses"
        assert-in "already exists" $second.out "because there is a policy already"
        assert-in "# mine" (open --raw $dest) "and leaves it as it was"

        assert-ok (jj-vet $work [init --force]) "--force replaces it"
        assert-not-in "# mine" (open --raw $dest) "with the skeleton"
      }
    }

    {
      name: "init --detect starts from the hook runner it finds"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        write-files $work { "lefthook.yml": "pre-commit:\n  commands: {}\n" }

        let r = (jj-vet $work [init --detect])
        assert-ok $r "init --detect passes"
        assert-in "wired to lefthook, detected from lefthook.yml" $r.out "naming what it found"
        assert-eq (listed $work "push") ["lefthook"] "the policy holds a check for that runner"
        (assert-in "workspace = true" (open --raw ($work | path join "jj-vet.toml"))
          "run in the working copy, the only place a git-based runner works")
      }
    }

    {
      name: "init --detect with no runner writes the skeleton"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))

        let r = (jj-vet $work [init --detect])
        assert-ok $r "init --detect passes"
        assert-not-in "wired to" $r.out "claiming no runner"
        assert-eq (listed $work "push") ["build"] "and the policy is the ordinary skeleton"
      }
    }

    {
      name: "checks lists a stage without running it"
      run: {|ctx|
        let log = ($ctx.dir | path join "count.log")
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (counter "count" $log) + r#'
[checks.nightly]
command = "true"
doc = "the slow one"
requires = ["jj-vet-test-no-such-tool"]
stages = ["ci"]

[checks.retired]
command = "true"
enabled = false
stages = ["push", "ci"]
'#))

        assert-eq (listed $work "push") ["count"] "the push stage holds the one enabled check in it"
        (assert-eq (listed $work "ci") ["count" "nightly"]
          "and ci holds two, a missing tool being the business of whoever runs them")

        let table = (jj-vet $work [checks ci])
        assert-ok $table "without --json it passes too"
        assert-in "the slow one" $table.out "and shows what the policy says each check is for"

        let raw = (jj-vet $work [checks ci --json])
        (assert-eq ($raw.out | from json | where check == "nightly" | get doc) ["the slow one"]
          "the same is in the JSON")
        assert-eq ($raw.out | str trim | lines | length) 1 "which is one line"
        assert-eq (runs $log) 0 "no check ran"
      }
    }

    {
      name: "checks without a policy says how to get one"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))

        let r = (jj-vet $work [checks])
        assert-fails $r "checks fails"
        assert-in "run `jj-vet init`" $r.out "pointing at init"
      }
    }

    {
      name: "checks reads jj-vet.toml and no other location"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        mkdir ($work | path join ".jj-ci")
        (header) + (passing-check) | save --force --raw ($work | path join ".jj-ci" "config.toml")
        (header) + (passing-check) | save --force --raw ($work | path join ".jj-ci.toml")

        let r = (jj-vet $work [checks])
        assert-fails $r "a policy at the old locations is not read"
        assert-in "no jj-vet.toml" $r.out "and the only name given is jj-vet.toml"

        policy $work ((header) + (passing-check))
        assert-eq (listed $work "push") ["fine"] "while jj-vet.toml at the root is"
      }
    }

    {
      name: "install prints the jj aliases and writes nothing"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        let push = (["util" "exec" "--"] ++ (self-cmd) ++ ["push"])

        let both = (jj-vet $work [install])
        assert-ok $both "install passes"
        let quoted = ($push | each { |a| '"' + ($a | str replace --all '\' '\\') + '"' } | str join " ")
        (assert-in $"push = [ ($quoted) ];" $both.out
          "the home-manager block names nu and mod.nu by absolute path")

        let toml = (jj-vet $work [install --format toml])
        let aliases = ($toml.out | from toml | get aliases)
        (assert-eq $aliases.vet (["util" "exec" "--"] ++ (self-cmd) ++ ["vet"])
          "--format toml prints TOML whose vet alias runs nu on mod.nu")
        assert-eq $aliases.push $push "and so does its push alias"
        assert-not-in "home-manager" $toml.out "alone"

        let nix = (jj-vet $work [install --format nix])
        assert-in "programs.jujutsu.settings.aliases" $nix.out "--format nix prints the home-manager block"
        assert-not-in "[aliases]" $nix.out "alone"

        let bare = (jj-vet $work [install --format toml --on-path])
        (assert-eq ($bare.out | from toml | get aliases.vet) ["util" "exec" "--" "jj-vet" "vet"]
          "--on-path names it the way PATH would find it")

        (assert-in "not installed" (doctor-field (jj-vet $work [doctor]).out "alias jj vet")
          "and after all of that no alias exists")
      }
    }

    {
      name: "install --write sets aliases that run jj-vet"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (passing-check)))

        # The suite's own jj config is shared by every case, so this one writes
        # to a copy.
        let config = ($ctx.dir | path join "jj-config.toml")
        cp $env.JJ_CONFIG $config

        with-env { JJ_CONFIG: $config } {
          let r = (jj-vet $work [install --write])
          assert-ok $r "install --write passes"
          assert-in "aliases vet and push written" $r.out "saying what it wrote"
          (assert-not-in "not installed" (doctor-field (jj-vet $work [doctor]).out "alias jj push")
            "doctor sees the alias")

          let ran = (jj-run $work [vet])
          assert-ok $ran "`jj vet` now runs the stage"
          assert ((verdict-of $ran.out "fine") != "") "and the check reported through it"
        }
      }
    }

    {
      name: "install --write refuses a config a dotfile manager owns"
      skip: {|ctx| symlink-unsupported $ctx.dir }
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        let real = ($ctx.dir | path join "generated.toml")
        let link = ($ctx.dir | path join "jj-config.toml")
        cp $env.JJ_CONFIG $real
        make-symlink $link $real

        with-env { JJ_CONFIG: $link } {
          let r = (jj-vet $work [install --write])
          assert-fails $r "install --write refuses"
          assert-in "is a symlink" $r.out "saying the file is generated"
          assert-in "install --format nix" $r.out "and what to do instead"
        }
        assert-not-in "aliases" (open --raw $real) "nothing was written through the link"
      }
    }

    {
      name: "completions declares the two aliases under the names given"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))

        let default = (jj-vet $work [completions nushell])
        assert-ok $default "completions nushell passes"
        assert-in 'export extern "jj vet"' $default.out "it declares jj vet"
        assert-in 'export extern "jj push"' $default.out "and jj push"

        let renamed = (jj-vet $work [completions nushell --vet-alias check --push-alias publish])
        assert-in 'export extern "jj check"' $renamed.out "--vet-alias renames the first"
        assert-in 'export extern "jj publish"' $renamed.out "--push-alias the second"
        assert-not-in 'export extern "jj vet"' $renamed.out "and the default names are gone"

        let file = ($ctx.dir | path join "completions.nu")
        $default.out | save --force --raw $file
        let loaded = (^$nu.current-exe --no-config-file -c $"source '($file)'" | complete)
        assert-eq $loaded.exit_code 0 "what it prints is a file nushell will source"

        let other = (jj-vet $work [completions fish])
        assert-fails $other "another shell is refused"
        assert-in "jj-vet ships nushell only" $other.out "saying why"
      }
    }

    {
      name: "policy prints a file's policy with every default applied, with no repository"
      run: {|ctx|
        let dir = ($ctx.dir | path join "plain")
        mkdir $dir
        let file = ($dir | path join "jj-vet.toml")
        (header) + "[checks.message]\ncommand = \"true\"\ninput = \"description\"\n"
        | save --force --raw $file

        let r = (jj-vet $dir [policy $file --json])
        assert-ok $r "it needs no repository"
        let check = ($r.out | from json | get checks | first)
        assert-eq $check.stages ["push"] "a stage defaults to push"
        assert-eq $check.scope "each" "a description check visits every commit"
        assert-eq $check.workspace true "and needs no checkout"
        assert ($check.identity | is-not-empty) "each check carries its identity"

        assert-fails (jj-vet $dir [policy ($dir | path join "absent.toml")]) "a missing file is an error"
      }
    }

    {
      name: "autodetect stands a detected runner in for checks the policy does not declare"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        "" | save --force --raw ($work | path join "lefthook.yml")
        policy $work "[jj-vet]\nautodetect = true\n"
        assert-eq (listed $work "push") ["lefthook"] "the runner becomes a push check"

        policy $work ("[jj-vet]\nautodetect = true\n" + (passing-check))
        assert-eq (listed $work "push") ["fine"] "until the policy declares checks of its own"
      }
    }

    {
      name: "doctor names what jj-ci left behind, and its rendered block stops a run"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (passing-check)))
        (header) + (passing-check) | save --force --raw ($work | path join ".jj-ci.toml")
        mkdir ($work | path join ".jj" "jj-ci" "v1")

        let config = (jj-ok $work [config path --repo] | str trim)
        mkdir ($config | path dirname)
        ("# >>> jj-ci managed — generated from .jj-ci.toml >>>\n"
          + "fileset-aliases.OLD = \"all()\"\n# <<< jj-ci managed <<<\n")
        | save --force --raw $config

        let doctor = (jj-vet $work [doctor])
        assert-in ".jj-ci.toml" $doctor.out "doctor names the policy under its old name"
        assert-in ".jj/jj-ci" (slashes $doctor.out) "and the old state directory"
        assert-in "# <<< jj-ci managed <<<" $doctor.out "and which lines of the rendered block to delete"

        let r = (jj-vet $work [vet])
        assert-fails $r "a run refuses the old block rather than adding a colliding one"
        assert-in "jj-ci, jj-vet's former name" $r.out "and says whose block it is"
      }
    }

    {
      name: "the package finds its own jj and git, with neither on PATH"
      skip: {|ctx| if (packaged) { null } else { "only the package names jj and git by store path" } }
      run: {|ctx|
        let work = (git-repo ($ctx.dir | path join "repo"))
        policy $work ((header) + (passing-check))
        git-commit $work "feat: policy"

        let nowhere = ($ctx.dir | path join "empty-path")
        mkdir $nowhere
        let r = (with-env { PATH: [$nowhere] } { jj-vet $work [vet] })
        assert-ok $r "a git repository is checked with nothing on PATH"
        assert ((verdict-of $r.out "fine") != "") "through jj-vet's own jj"
      }
    }

    {
      name: "the packaged Nushell module answers to jj-vet"
      skip: {|ctx| if (packaged) { null } else { "the source tree's directory is named for wherever it was cloned" } }
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (passing-check)))
        cd $work
        let module = (entry | path dirname)
        let r = (^$nu.current-exe --no-config-file -c $"use r#'($module)'#; jj-vet checks --json" | complete)
        assert-eq $r.exit_code 0 "`use` of the packaged directory loads"
        assert-eq ($r.stdout | from json | get check) ["fine"] "and its commands carry the jj-vet prefix"
      }
    }
  ]
}

def listed [work: string, stage: string]: nothing -> list<string> {
  let r = (jj-vet $work [checks $stage --json])
  if $r.code != 0 {
    error make --unspanned { msg: $"checks ($stage) --json failed:\n($r.out)" }
  }
  $r.out | from json | get check | sort
}
