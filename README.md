# vvm

A project-scoped V version manager. A project pins its V in `.v-version`, with patches if V needs them. `vvm` builds that V for the project and runs every V command through it:

```sh
vvm install 0.4.8        # pin V 0.4.8 in ./.v-version and build it
vvm run main.v           # `v run main.v` with the project's V
vvm test .               # any V command works the same way
```

When `.v-version` or a patch changes, the next `vvm` call rebuilds the project V before it runs your command.

## Install

vvm is written in V, so the first build needs any V on your PATH:

```sh
git clone <this repo> ~/projects/vvm && cd ~/projects/vvm
v -prod -o ~/.local/bin/vvm .
```

## Use plain `v`

Add this line to `~/.zshrc` or `~/.bashrc`:

```sh
eval "$(vvm shellenv)"
```

It puts a `v` shim first on your PATH, in `~/.vvm/shims` (or `$VVM_HOME/shims`). Inside a project, meaning any directory with a `.v-version` in it or above it, `v` is the project V, built on first use. Everywhere else it is your system V. Like rbenv or asdf, it needs no activation step and no `cd` hook.

To pin one project's V in a shell instead, like virtualenv:

```sh
vvm activate      # this project's V goes first on PATH, built first if needed
v run main.v
vvm deactivate    # restore PATH
```

`vvm activate` and `vvm deactivate` change the current shell through the `vvm` shell function that `shellenv` defines. Without it, run `eval "$(vvm activate)"`. The shell code is POSIX, for zsh and bash.

## `.v-version`

```text
# One version: a full commit hash, a tag (0.4.8, weekly.2024.40) or a branch (master).
49692e6f06996d96628682c156ac9aa5748f382b

repo https://github.com/vlang/v          # optional: build from a fork
patch tools/compiler-patches/fix.patch    # optional, repeatable, relative to the project
```

vvm also applies every `.v-patches/*.patch`, by name, after the `patch` lines. A file holding only a commit hash, as most projects have, works as is.

The project is the nearest directory, upwards from where you run vvm, that holds a `.v-version`.

A branch or tag stays on the commit it first resolved to. `vvm install --update` moves it to the newest one. Short commit hashes can't be fetched, so write the full 40 characters.

## Commands

| Command | What it does |
|---|---|
| `vvm shellenv` | Prints the shell setup above and writes the `v` shim. |
| `vvm activate` / `vvm deactivate` | Puts the project V first on PATH in this shell, or restores PATH. |
| `vvm <v args>` | Runs the project V: `vvm run x.v`, `vvm fmt -w .`, `vvm version`. Builds it first when needed. |
| `vvm v <v args>` | The same, for V commands that vvm uses too: `vvm v install mod`, `vvm v help`. |
| `vvm install [version]` | Builds the pinned V. With a version, pins it first, creating `.v-version` when there is none. `--update`, `--force`, `--bootstrap=make\|host`, `-v` to stream the build. |
| `vvm src` | Prints the path of the project V's sources, to edit them. |
| `vvm rebuild` | Rebuilds the project V with itself, after you edit its sources. |
| `vvm patch [list]` | Lists the patches, in the order they apply. |
| `vvm patch diff` | Shows unsaved edits to V's sources. |
| `vvm patch save <name>` | Saves those edits as `.v-patches/NNN-<name>.patch` and rebuilds. |
| `vvm patch reset` | Drops unsaved edits. |
| `vvm status` | Shows the version, the commit it built, the patches and whether it is up to date. |
| `vvm which` | Prints the path of the project V, e.g. for an editor's V path setting. |
| `vvm clean` | Deletes the project's V build. |

## Patching V

```sh
vvm install                                  # build the pinned V
$EDITOR "$(vvm src)/vlib/v/checker/checker.v"   # edit V itself
vvm rebuild && vvm run repro.v               # try the change
vvm patch save fix-generic-alias             # -> .v-patches/001-fix-generic-alias.patch
git add .v-version .v-patches                # commit the pin and the patch
```

In the project's V sources, vvm checks out the pinned commit and commits each patch on top. So `vvm patch save` records only your new edits, as a diff against the patches before it. Anyone who clones the project gets the same patched V on their first `vvm` call.

vvm won't rebuild over unsaved edits. Save them or reset them first.

## How it builds

Each project's build lives in `~/.vvm/projects/<name>-<hash of its path>/` (or under `$VVM_HOME`), outside the project, so `v test .` and `v fmt .` never walk into V's sources. It holds:

- `v/`: a shallow git checkout of the pinned commit, with the patches committed on top, and the V binary built there.
- `state.json`: the version, commit and patch hashes the binary was built from. vvm compares it with `.v-version` on every call; no network access is needed when nothing changed.
- `build.log`: the output of the last build.

The default bootstrap is V's own `make`. Run alone, `make` pulls the newest C snapshot from `vlang/vc`, which can't build an older V. So vvm checks out the snapshot generated from the pinned commit first (each `vlang/vc` commit names its V commit), or the newest snapshot before it for a commit `vlang/vc` doesn't have, such as one from a fork. Then it runs `make local=1`, which keeps that snapshot. It needs network access and a C compiler. `--bootstrap=host` (or `VVM_BOOTSTRAP=host`) builds `cmd/v` with the V on your PATH, or `VVM_HOST_V`, instead. That works offline, but only when that V can compile the pinned sources.

vvm supports macOS and Linux. On Windows, only `--bootstrap=host` can work, and it is untested.
