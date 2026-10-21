# The commands that run no check: writing a policy, listing one, and wiring
# jj-ci into jj. What these assert is docs/install.md and the last sections of
# docs/commands.md.

const HERE = path self "."
use $"($HERE)/harness.nu" *

export def setup-cases []: nothing -> list<record> {
  [
    {
      name: "init writes a policy that loads, and will not replace one"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        let dest = ($work | path join ".jj-ci.toml")

        assert-ok (jj-ci $work [init]) "init passes"
        assert-exists $dest "and wrote the policy"
        (assert-eq (listed $work "push") ["build"]
          "which loads, and holds the one check the skeleton leaves uncommented")

        "# mine\n" + (header) | save --force --raw $dest
        let second = (jj-ci $work [init])
        assert-fails $second "a second init refuses"
        assert-in "already exists" $second.out "because there is a policy already"
        assert-in "# mine" (open --raw $dest) "and leaves it as it was"

        assert-ok (jj-ci $work [init --force]) "--force replaces it"
        assert-not-in "# mine" (open --raw $dest) "with the skeleton"
      }
    }

    {
      name: "init --detect starts from the hook runner it finds"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        write-files $work { "lefthook.yml": "pre-commit:\n  commands: {}\n" }

        let r = (jj-ci $work [init --detect])
        assert-ok $r "init --detect passes"
        assert-in "wired to lefthook, detected from lefthook.yml" $r.out "naming what it found"
        assert-eq (listed $work "push") ["lefthook"] "the policy holds a check for that runner"
        (assert-in "workspace = true" (open --raw ($work | path join ".jj-ci.toml"))
          "run in the working copy, the only place a git-based runner works")
      }
    }

    {
      name: "init --detect with no runner writes the skeleton"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))

        let r = (jj-ci $work [init --detect])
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
command = ["true"]
doc = "the slow one"
requires = ["jj-ci-test-no-such-tool"]
stages = ["ci"]

[checks.retired]
command = ["true"]
enabled = false
stages = ["push", "ci"]
'#))

        assert-eq (listed $work "push") ["count"] "the push stage holds the one enabled check in it"
        (assert-eq (listed $work "ci") ["count" "nightly"]
          "and ci holds two, a missing tool being the business of whoever runs them")

        let table = (jj-ci $work [checks ci])
        assert-ok $table "without --json it passes too"
        assert-in "the slow one" $table.out "and shows what the policy says each check is for"

        let raw = (jj-ci $work [checks ci --json])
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

        let r = (jj-ci $work [checks])
        assert-fails $r "checks fails"
        assert-in "run `jj-ci init`" $r.out "pointing at init"
      }
    }

    {
      name: "install prints the jj aliases and writes nothing"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        let entry = (self-cmd | last | path dirname | path join "bin" "jj-ci")

        let both = (jj-ci $work [install])
        assert-ok $both "install passes"
        (assert-in $'ci = ["util", "exec", "--", "($entry)", "ci"]' $both.out
          "the TOML block names jj-ci by absolute path")
        (assert-in $'push = [ "util" "exec" "--" "($entry)" "push" ];' $both.out
          "and so does the home-manager one")

        let toml = (jj-ci $work [install --format toml])
        assert-in "[aliases]" $toml.out "--format toml prints the TOML block"
        assert-not-in "home-manager" $toml.out "alone"

        let nix = (jj-ci $work [install --format nix])
        assert-in "programs.jujutsu.settings.aliases" $nix.out "--format nix prints the home-manager block"
        assert-not-in "[aliases]" $nix.out "alone"

        let bare = (jj-ci $work [install --format toml --on-path])
        (assert-in 'ci = ["util", "exec", "--", "jj-ci", "ci"]' $bare.out
          "--on-path names it the way PATH would find it")

        (assert-in "not installed" (doctor-field (jj-ci $work [doctor]).out "alias jj ci")
          "and after all of that no alias exists")
      }
    }

    {
      name: "install --write sets aliases that run jj-ci"
      run: {|ctx|
        let work = (jj-policy-repo ($ctx.dir | path join "repo") ((header) + (passing-check)))

        # The suite's own jj config is shared by every case, so this one writes
        # to a copy.
        let config = ($ctx.dir | path join "jj-config.toml")
        cp $env.JJ_CONFIG $config

        with-env { JJ_CONFIG: $config } {
          let r = (jj-ci $work [install --write])
          assert-ok $r "install --write passes"
          assert-in "aliases ci and push written" $r.out "saying what it wrote"
          (assert-not-in "not installed" (doctor-field (jj-ci $work [doctor]).out "alias jj push")
            "doctor sees the alias")

          let ran = (jj-run $work [ci])
          assert-ok $ran "`jj ci` now runs the stage"
          assert ((verdict-of $ran.out "fine") != "") "and the check reported through it"
        }
      }
    }

    {
      name: "install --write refuses a config a dotfile manager owns"
      run: {|ctx|
        let work = (jj-repo ($ctx.dir | path join "repo"))
        let real = ($ctx.dir | path join "generated.toml")
        let link = ($ctx.dir | path join "jj-config.toml")
        cp $env.JJ_CONFIG $real
        ^ln -s $real $link

        with-env { JJ_CONFIG: $link } {
          let r = (jj-ci $work [install --write])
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

        let default = (jj-ci $work [completions nushell])
        assert-ok $default "completions nushell passes"
        assert-in 'export extern "jj ci"' $default.out "it declares jj ci"
        assert-in 'export extern "jj push"' $default.out "and jj push"

        let renamed = (jj-ci $work [completions nushell --ci-alias check --push-alias publish])
        assert-in 'export extern "jj check"' $renamed.out "--ci-alias renames the first"
        assert-in 'export extern "jj publish"' $renamed.out "--push-alias the second"
        assert-not-in 'export extern "jj ci"' $renamed.out "and the default names are gone"

        let file = ($ctx.dir | path join "completions.nu")
        $default.out | save --force --raw $file
        let loaded = (^$nu.current-exe --no-config-file -c $"source ($file)" | complete)
        assert-eq $loaded.exit_code 0 "what it prints is a file nushell will source"

        let other = (jj-ci $work [completions fish])
        assert-fails $other "another shell is refused"
        assert-in "jj-ci ships nushell only" $other.out "saying why"
      }
    }
  ]
}

def listed [work: string, stage: string]: nothing -> list<string> {
  let r = (jj-ci $work [checks $stage --json])
  if $r.code != 0 {
    error make --unspanned { msg: $"checks ($stage) --json failed:\n($r.out)" }
  }
  $r.out | from json | get check | sort
}
