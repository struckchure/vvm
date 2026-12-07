# vvm

A project-scoped V version manager. A project pins its V in `.v-version`, with patches if V needs them. `vvm` builds that V for the project and runs every V command through it:

```sh
vvm install 0.4.8        # pin V 0.4.8 in ./.v-version and build it
vvm run main.v           # `v run main.v` with the project's V
vvm test .               # any V command works the same way
```

When `.v-version` or a patch changes, the next `vvm` call rebuilds the project V before it runs your command.

## Install

Prebuilt binaries for macOS, Linux and Windows are on the [releases page](https://github.com/struckchure/vvm/releases). The installer picks the right one and checks its sha256:

```sh
curl -fsSL https://raw.githubusercontent.com/struckchure/vvm/main/install.sh | sh
```

`VVM_VERSION=v0.3.0` pins a release; `VVM_BIN_DIR` changes the directory (default `~/.local/bin`). To build vvm from source instead, use any V: `v -prod -o ~/.local/bin/vvm .`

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

`vvm activate` and `vvm deactivate` change the current shell through the `vvm` shell function that `shellenv` defines. Without it, run `eval "$(vvm activate)"`.

In PowerShell, add `vvm shellenv | Out-String | Invoke-Expression` to your profile instead. On Windows, `shellenv` also writes a `v.cmd` shim for cmd and PowerShell. `--shell=sh` or `--shell=pwsh` picks the syntax explicitly; Git Bash takes `sh`.

## `.v-version`

```text
# One version: a full commit hash, a tag (0.5.1) or a branch (master).
49692e6f06996d96628682c156ac9aa5748f382b

repo https://github.com/vlang/v                      # optional: build from a fork
patch tools/compiler-patches/fix.patch               # optional, repeatable, relative to the project
vc aaf7a08c4a3186b43bb827c01d7acb370d6539fd          # optional: the C snapshot to bootstrap from
vc windows 99533a7cecef5d59f7bf01ee5034f24b759ce294  # optional: the same, for one OS
```

vvm also applies every `.v-patches/*.patch`, by name, after the `patch` lines. A file holding only a commit hash works as is. The project is the nearest directory, upwards from where you run vvm, that holds a `.v-version`.

[docs/v-version.md](docs/v-version.md) is the full reference: the syntax, every declaration and its values, patch order, how vvm picks a C snapshot, what rebuilds V, and the errors.

## Commands

| Command | What it does |
|---|---|
| `vvm shellenv` | Prints the shell setup above and writes the `v` shim. |
| `vvm activate` / `vvm deactivate` | Puts the project V first on PATH in this shell, or restores PATH. |
| `vvm <v args>` | Runs the project V: `vvm run x.v`, `vvm fmt -w .`, `vvm version`. Builds it first when needed. |
| `vvm v <v args>` | The same, for V commands that vvm uses too: `vvm v install mod`, `vvm v help`. |
| `vvm install [version]` | Builds the pinned V, optimised. With a version, pins it first, creating `.v-version` when there is none. `--update`, `--force`, `--strict`, `--bootstrap=make\|host`, `-v` to stream the build. |
| `vvm src` | Prints the path of the project V's sources, to edit them. |
| `vvm rebuild` | Rebuilds the project V with itself, after you edit its sources. A quick build; `--prod` makes the optimised one. |
| `vvm patch [list]` | Lists the patches, in the order they apply. |
| `vvm patch diff` | Shows unsaved edits to V's sources. |
| `vvm patch save <name>` | Saves those edits as `.v-patches/NNN-<name>.patch` and rebuilds. |
| `vvm patch save --into <file>` | Folds them into `<file>`, the last patch, instead: it becomes the full diff from the commit before it. For projects that keep one cumulative patch. |
| `vvm patch reset` | Drops unsaved edits. |
| `vvm status` | Shows the version, the commit it built, the patches and whether it is up to date. |
| `vvm which [--strict]` | Prints the path of the project V, e.g. for an editor's V path setting or a CI step. `--strict` fails when V's sources have unsaved edits, so scripts never run on a hand-edited compiler. |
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

The default bootstrap is V's own `make`. Run alone, `make` pulls the newest C snapshot from `vlang/vc`, which can't build an older V. So vvm checks out the snapshot generated from the pinned commit first (each `vlang/vc` commit names its V commit), or the newest snapshot before it for a commit `vlang/vc` doesn't have, such as one from a fork. A `vc` line in `.v-version` overrides that choice, for every OS or for one, when a snapshot is known to fail somewhere (for example, on one C library). Then it runs `make local=1` (`makev.bat --local` on Windows), which keeps that snapshot. It needs network access and a C compiler. `--bootstrap=host` (or `VVM_BOOTSTRAP=host`) builds `cmd/v` with the V on your PATH, or `VVM_HOST_V`, instead. That works offline, but only when that V can compile the pinned sources.

The bootstrap leaves a V compiled without optimisation. vvm then rebuilds V with itself using `-prod` and the system C compiler, which takes a few minutes and makes the compiler several times faster on large programs. `vvm patch save` does the same. If that build fails, vvm falls back to a quick build. Set `VVM_QUICK_BUILD=1` to always use the quick build.

vvm runs on macOS, Linux and Windows; CI builds and runs a pinned V on all three.
