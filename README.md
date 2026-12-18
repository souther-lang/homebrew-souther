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

`--no-fork` opens the pull request from a branch of this repository: only such a pull request is
published by a label. It drops any `revision` line, since a new version supersedes the rebuild the
revision stood for. The `bottle do` block stays and is rewritten when the bottle is published.

`brew test-bot` then builds a bottle on macOS and Linux, installs from it and runs the formula's
test. Once every test-bot job is green, label the pull request `pr-pull`. That publishes the bottles
to a release on this repository, commits the `bottle do` block, pushes to `main`, closes the pull
request and deletes its branch.

What is published is decided by `bin/what-to-publish.sh` before anything is: the pull request at
the commit the label saw, and the newest run of `tests.yml` on that commit. `brew pr-pull` picks
its run by the same rule, and the bottles are downloaded first and published only once the same
decision, taken again, names the same run.

The script refuses a draft, a pull request into a branch other than `main` or labelled
`CI-syntax-only` or `CI-no-bottles`, a head that has moved, and a branch with another open pull
request. It refuses a newest run that was not made for this pull request into `main` (from another
branch, by a push, or before its base was last changed), that has not completed or did not succeed,
or that did not upload bottles for exactly its test-bot jobs. A closed pull request was published
already, and is left alone. The branch is deleted only while it still names the published commit.

A pull request from a fork is not published by a label. Someone who has read it publishes it from
the Actions tab: run `brew pr-pull` from `main` with the pull request's number and the full commit
that was read. The same decision holds for it.
