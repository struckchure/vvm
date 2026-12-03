# `.v-version` reference

`.v-version` pins the V a project builds with: one V version, plus optional
declarations for where V comes from, the patches applied to it and the C
snapshot it bootstraps from. vvm reads the nearest `.v-version` at or above
the working directory; that directory is the project root.

```text
# Volery's pin: V master on 2026-12-03.
49692e6f06996d96628682c156ac9aa5748f382b

repo https://github.com/vlang/v                      # where V comes from
patch tools/compiler-patches/extra.patch             # applied first
vc linux aaf7a08c4a3186b43bb827c01d7acb370d6539fd    # C snapshot on Linux
vc windows 99533a7cecef5d59f7bf01ee5034f24b759ce294  # C snapshot on Windows
```

A file holding only a commit hash is a complete `.v-version`.

## Syntax

- One declaration per line. Fields are separated by spaces or tabs.
- `#` starts a comment, which runs to the end of the line, on its own line or
  after a declaration.
- Blank lines and comments are ignored, and so is their position: moving or
  editing them never rebuilds V.
- A line whose first word is `repo`, `patch` or `vc` is that declaration.
  Any other line is the version, and must be a single word.
- Errors name the line: `.v-version:4: ...`.

## Declarations

### The version (required, exactly one)

```text
49692e6f06996d96628682c156ac9aa5748f382b    # a commit
0.5.1                                       # a tag
weekly.2024.40                              # a tag
master                                      # a branch
```

Anything `git fetch origin <ref>` accepts from `repo`:

| Kind | Notes |
|---|---|
| Full commit hash | 40 hex characters. The most reproducible choice. |
| Short commit hash | Not fetchable from GitHub. vvm stops and asks for the full 40 characters. |
| Tag | Resolved to a commit on first install. |
| Branch | Resolved to its newest commit on first install, then stays there. `vvm install --update` moves it to the newest commit again. |

Writing a different version rebuilds V on the next `vvm` or `v` call.
`vvm install <version>` rewrites only this line, keeping comments and other
declarations; it creates `.v-version` in the working directory when there is
none.

No version line is an error. A second one is an error too.

### `repo <url>` (optional, at most one)

```text
repo https://github.com/me/v
```

The Git repository V is fetched from. The default is
`https://github.com/vlang/v`. Use it for a fork; the version then names a
commit, tag or branch of that fork. Any URL `git fetch` accepts works,
including SSH and local paths. Changing it rebuilds V.

### `patch <path>` (optional, repeatable)

```text
patch tools/compiler-patches/generics.patch
patch third_party/v-fix.patch
```

A patch to apply on top of the version, with `git apply`. The path is
relative to the project root, and the file must exist.

Order of application:

1. The `patch` lines, in the order written.
2. Every file in `.v-patches/` whose name ends in `.patch`, sorted by name.
   Other files there are ignored.

A file named both ways is applied once, at its `patch` line. vvm commits each
patch on top of the pinned commit in its own V checkout, so each one applies
to the result of those before it. A patch that does not apply stops the build
and names the patch.

Adding, removing, reordering or editing a patch (by its content's sha256)
rebuilds V. `vvm patch save <name>` writes new patches as
`.v-patches/NNN-<name>.patch`; `vvm patch save --into <file>` rewrites the
last patch instead.

### `vc [os] <commit>` (optional)

```text
vc aaf7a08c4a3186b43bb827c01d7acb370d6539fd          # every OS
vc windows 99533a7cecef5d59f7bf01ee5034f24b759ce294  # Windows only
```

The [vlang/vc](https://github.com/vlang/vc) commit whose C source of V
(`v.c`, `v_win.c` on Windows) bootstraps the build. `<commit>` is a full
40-character hash. `<os>` is one of `linux`, `macos`, `windows`, `freebsd`,
`openbsd` or `netbsd`.

At most one line without an OS, and at most one per OS. On a given OS, its
own line wins over the line without one. With neither, vvm picks the
snapshot itself:

1. the vc commit generated from the pinned V commit (vc commit messages name
   it), or else
2. the newest vc commit from before the pinned commit's date, for example for
   a fork's commit.

Pin one when that choice fails to compile somewhere, such as one C library or
one OS. Changing the pin for the OS you are on rebuilds V; pins for other
OSes do not. Only the default bootstrap (`make`) uses it;
`--bootstrap=host` builds from an installed V instead.

## What rebuilds V

vvm records what it built in `~/.vvm/projects/<project>-<hash>/state.json`
and compares it with `.v-version` on every call. V is rebuilt when any of
these differ:

- the version, as written;
- `repo`;
- the patch list: paths, order and content;
- the `vc` pin for this OS.

Comments, blank lines and the order of declarations do not count. A branch or
tag that moved upstream does not count either, until `vvm install --update`.

## Errors

| Line | Error |
|---|---|
| none or only comments | names no V version |
| two version lines | second version |
| `patch` or `repo` without a value, or with two | takes one value |
| two `repo` lines | a second `repo` line |
| `vc` with an unknown OS, or the wrong number of fields | write `vc <commit>` or `vc <os> <commit>` |
| `vc` with a short hash | takes a full 40-character vlang/vc commit |
| two `vc` lines for one OS, or two without an OS | a second `vc` line |
| unknown first word with more fields (`pach a.patch`) | unknown directive |
| `patch` naming a missing file | names a missing patch (on install) |
