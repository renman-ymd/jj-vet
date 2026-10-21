# Where the two backends meet: which one a repository gets, and the one thing
# the git side refuses outright.
#
# A colocated repository is the only place the question is interesting, since
# it is the only one where both answers are available.

const HERE = path self "."
use $"($HERE)/harness.nu" *

export def shared-cases []: nothing -> list<record> {
  [
    {
      name: "a colocated repository is driven with jj unless told otherwise"
      run: {|ctx|
        let work = (colocated $ctx)

        let found = (jj-ci $work [doctor])
        assert-ok $found "doctor runs"
        assert-eq (doctor-field $found.out "driven with") "jj" "detection picks jj"
        assert-eq (doctor-field $found.out "colocated") "yes" "and knows it is colocated"

        let forced = (jj-ci $work [doctor --vcs jj])
        assert-eq (doctor-field $forced.out "driven with") "jj" "--vcs jj says the same"
        (assert-absent ($work | path join ".git" "jj-ci")
          "and neither of them built the repository the git path needs")
      }
    }

    {
      name: "--vcs git drives a colocated repository through the git path"
      run: {|ctx|
        let work = (colocated $ctx)

        let doctor = (jj-ci $work [doctor --vcs git])
        assert-ok $doctor "doctor runs with --vcs git"
        assert-eq (doctor-field $doctor.out "driven with") "git" "it reports the git backend"
        (assert-eq (doctor-field $doctor.out "jj repository")
          ($work | path join ".git" "jj-ci" "shadow")
          "and the shadow it keeps inside .git")

        # --here is the half that cannot be faked: under jj it is the revision
        # @, and under git a commit built out of the working tree.
        let here = (jj-ci $work [ci --here --stage ci --vcs git])
        assert-ok $here "ci --here --vcs git passes"
        assert-in "the working tree" $here.out "and read the working tree, the way git does"

        let native = (jj-ci $work [ci --here --stage ci])
        assert-ok $native "ci --here passes on the jj side too"
        assert-in "in @" $native.out "where the same flag means the revision @"
      }
    }

    {
      name: "JJ_CI_VCS forces the backend too"
      run: {|ctx|
        let work = (colocated $ctx)

        let as_git = (with-env { JJ_CI_VCS: "git" } { jj-ci $work [doctor] })
        assert-eq (doctor-field $as_git.out "driven with") "git" "JJ_CI_VCS=git picks git"

        let as_jj = (with-env { JJ_CI_VCS: "jj" } { jj-ci $work [doctor] })
        assert-eq (doctor-field $as_jj.out "driven with") "jj" "JJ_CI_VCS=jj picks jj"

        let nonsense = (with-env { JJ_CI_VCS: "banana" } { jj-ci $work [ci --stage ci] })
        assert-fails $nonsense "an unknown name is refused"
        assert-in "unknown vcs banana" $nonsense.out "by name"
      }
    }

    {
      name: "--fix is refused under git"
      run: {|ctx|
        let work = (git-repo ($ctx.dir | path join "repo"))
        policy $work ((header) + (passing-check) + (formatter))
        git-commit $work "feat: policy" { "a.txt": "one\n" }

        let r = (jj-ci $work [ci --fix])
        assert-fails $r "ci --fix exits nonzero"
        assert-in "--fix rewrites the commits it formats" $r.out "saying why it cannot run here"
        (assert-in "drive this repository with jj" $r.out
          "and what to do instead")
      }
    }
  ]
}

# A colocated repository with a commit either backend can see: made with git,
# because jj exports its bookmarks to git refs but a jj repository with no
# bookmark leaves git with no HEAD at all.
def colocated [ctx: record]: nothing -> string {
  let work = (jj-colocated ($ctx.dir | path join "repo"))
  policy $work ((header) + (passing-check))
  git-commit $work "feat: policy" { "a.txt": "one\n" }
  $work
}
