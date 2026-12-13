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

The release's `souther`, the launcher with the jar appended, goes into the formula's `libexec`.
What the JVM is started with (the stack the compiler is supported on, its object layout, a UTF-8
locale where none is set) and the oldest Java it runs on are the launcher's, written by the build
that made the jar, so nothing here states them.

`bin/souther` points `JAVA_HOME` at the `openjdk` this tap depends on and runs the launcher, which
runs the Java `JAVA_HOME` names. An existing `JAVA_HOME` in the environment wins, so a machine that
already has a JDK uses that one, and the launcher refuses it by name if it is older than the build
needs.

## Usage

```sh
souther                                        # the commands and their options
souther run hello.sou --input '"world"'
souther compile model.sou -d out
souther doc --search "newtype"
```
