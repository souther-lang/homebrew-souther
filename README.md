# Souther Homebrew tap

The [Souther](https://github.com/souther-lang/souther) compiler and CLI, installed from the jar
attached to each GitHub Release.

```sh
brew install souther-lang/souther/souther
```

Or tap first, then install by bare name:

```sh
brew tap souther-lang/souther
brew install souther
```

Or, in a `brew bundle` `Brewfile`:

```ruby
tap "souther-lang/souther"
brew "souther"
```

## What it installs

`souther.jar` goes into the formula's `libexec`, and `bin/souther` is a launcher that runs it with
`-Xss4m` — the stack the compiler is supported on, since every phase descends what it builds by
recursion.

The launcher points `JAVA_HOME` at the `openjdk` this tap depends on. Souther's output is pinned to
the Java 25 class-file version, so the launcher asks for 25 or later. An existing `JAVA_HOME` in the
environment wins, so a machine that already has a JDK 25+ uses that one.

## Usage

```sh
souther                                        # the commands and their options
souther run hello.sou --input '"world"'
souther compile model.sou -d out
souther doc --search "newtype"
```

## Releasing a new version

`brew bump-formula-pr` writes the bump and opens the pull request. The URL is the one
`Formula/souther.rb` names, at the new tag, and its sha256 is the line for that asset in the
release's `SHA256SUMS`. Homebrew reads the version off the tag in the URL, so none is passed: a
`version` line beside a URL that already says it is what `brew audit` refuses as redundant.

```sh
brew bump-formula-pr --no-fork souther-lang/souther/souther \
  --url=https://github.com/souther-lang/souther/releases/download/vX.Y.Z/<the asset the formula names> \
  --sha256=<its sha256>
```

`--no-fork` opens the pull request from a branch of this repository, which the publish deletes
once it is done. It drops any `revision` line, since a new version supersedes the rebuild the
revision stood for. The `bottle do` block stays and is rewritten when the bottle is published.

`brew test-bot` then builds a bottle on macOS and Linux, installs from it and runs the formula's
test. Once every test-bot job is green, start the publish from `main`, naming the pull request and
the full commit whose test-bot run was read:

```sh
gh workflow run publish.yml -R souther-lang/homebrew-souther --ref main \
  -f pull_request=<number> -f head_sha=<full commit>
```

That publishes the bottles to a release on this repository, commits the `bottle do` block, pushes
to `main`, closes the pull request and deletes its branch. Only someone with write access can
start it. Nothing a pull request does starts it: a label does not, since the workflow runs
`brew pr-pull` with a write token over the pull request's formula.

What is published is decided by `bin/what-to-publish.sh` before anything is: the pull request at
the commit the run names, and the bottles artifacts, by id and digest, of the newest run of
`tests.yml` on that commit. `brew pr-pull` downloads the bottles and publishes nothing yet. The
decision is then taken again and has to come out the same, and `bin/what-was-pulled.sh` requires
the downloaded files to be byte for byte the decided artifacts' files, whichever run `brew pr-pull`
picked by its own rule. Only then are the bottles published.

The decision refuses a draft, a pull request into a branch other than `main` or labelled
`CI-syntax-only` or `CI-no-bottles`, a head that has moved, and a branch with another open pull
request. It refuses a newest run that was not made for this pull request into `main` (from another
branch, by a push, or before its base was last changed), that has not completed or did not succeed,
or whose bottles are not exactly `bottles_<os>` for each system in the test-bot matrix of `main`'s
`tests.yml`, or have expired. A closed pull request was published already, and is left alone. The branch is deleted
only while it still names the published commit.

A publish stops at the first step that fails, and what to do depends on which.

- Up to `Hold what was pulled to what was decided`, nothing is published: fix the cause and start
  it again.
- At `Upload bottles`, what is left depends on the release. A new version's bottles go to a draft
  release that is published only once all are uploaded, and starting it again uploads to that draft
  and replaces what it holds. A rebuild's bottles go to the version's release, which is published
  and holds the bottles `main` installs now: never delete it. Delete only the assets this publish
  uploaded, those named by the `filename` of each bottle in the decided artifacts' `.bottle.json`
  files (not their `local_filename`, which is the file's name in the artifact), then start it
  again, since a published release takes no second asset of the same name.
- At `Push commits`, the bottles are in the release and `main` does not name them, and starting it
  again fails at the upload. Write the commit by hand as `brew pr-upload` writes it. In a checkout
  of `main` tapped as `souther-lang/souther`, apply the pull request with
  `brew pr-pull --no-upload --tap=souther-lang/souther --head-sha=<sha> <number>`. Download each
  artifact the run decided on by the id its `Decide what to publish` step prints, with
  `gh api repos/souther-lang/homebrew-souther/actions/artifacts/<id>/zip > <id>.zip`, and unzip
  them into one directory. Run `brew bottle --merge --write *.bottle.json` there, check the
  `bottle do` block against the release, and push to `main`.
- At `Delete branch`, the publish is done. The step says why the branch was left, and it can be
  deleted by hand.

A pull request from a fork is published the same way, by someone who has read it, with the full
commit that was read. The same decision holds for it.
