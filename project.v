module main

import crypto.sha256
import os
import x.json2

struct Project {
	root string
mut:
	spec VersionSpec
}

struct PatchState {
	path   string // relative to the project root
	sha256 string
}

// State records what the project's V tree was last built from.
struct State {
	ref       string
	repo      string
	commit    string
	patches   []PatchState
	bootstrap string
	vc        string // the pinned C snapshot it bootstrapped from, '' when vvm chose one
}

fn load_project(start string) !Project {
	root := find_root(start) or {
		return error('no ${version_file} in ${os.real_path(start)} or its parents; run `vvm install <version>` to pin one here')
	}
	return Project{
		root: root
		spec: parse_version_spec(os.read_file(os.join_path(root, version_file))!)!
	}
}

// home is the project's build directory, ~/.vvm/projects/<name>-<hash of its path>.
// It sits outside the project so `v test .` and `v fmt .` never walk into V's sources.
fn (p Project) home() string {
	key := sha256.hexhash(p.root)[..12]
	return os.join_path(vvm_home(), 'projects', '${os.file_name(p.root)}-${key}')
}

fn (p Project) tree() string {
	return os.join_path(p.home(), 'v')
}

fn exe_name(name string) string {
	return if os.user_os() == 'windows' { name + '.exe' } else { name }
}

fn (p Project) vexe() string {
	return os.join_path(p.tree(), exe_name('v'))
}

fn (p Project) state_path() string {
	return os.join_path(p.home(), 'state.json')
}

fn (p Project) log_path() string {
	return os.join_path(p.home(), 'build.log')
}

fn (p Project) rel(path string) string {
	// Forward slashes on every OS, as in .v-version and patch file names.
	return path.trim_string_left(p.root + os.path_separator).replace('\\', '/')
}

// patch_files lists the patches to apply, in order: the `patch` lines of
// `.v-version`, then `.v-patches/*.patch` sorted by name. Absolute paths.
fn (p Project) patch_files() ![]string {
	mut out := []string{}
	for rel in p.spec.patches {
		path := os.real_path(os.join_path(p.root, rel))
		if !os.is_file(path) {
			return error('${version_file} names a missing patch: ${rel}')
		}
		if path !in out {
			out << path
		}
	}
	dir := os.join_path(p.root, patches_dir)
	if os.is_dir(dir) {
		mut names := os.ls(dir)!.filter(it.ends_with('.patch'))
		names.sort()
		for name in names {
			path := os.real_path(os.join_path(dir, name))
			if path !in out {
				out << path
			}
		}
	}
	return out
}

fn file_sha256(path string) !string {
	return sha256.sum256(os.read_bytes(path)!).hex()
}

fn (p Project) desired_patches() ![]PatchState {
	mut out := []PatchState{}
	for path in p.patch_files()! {
		out << PatchState{
			path:   p.rel(path)
			sha256: file_sha256(path)!
		}
	}
	return out
}

fn patches_key(ps []PatchState) string {
	return ps.map('${it.path}=${it.sha256}').join('\n')
}

fn (p Project) read_state() ?State {
	text := os.read_file(p.state_path()) or { return none }
	return json2.decode[State](text) or { return none }
}

fn (p Project) write_state(s State) ! {
	os.write_file(p.state_path(), json2.encode(s, prettify: true) + '\n')!
}

// unsaved_edits lists tracked files changed in V's sources since the last build or patch save.
fn (p Project) unsaved_edits() !string {
	if !os.is_dir(os.join_path(p.tree(), '.git')) {
		return ''
	}
	return git(p.tree(), 'status', '--porcelain', '--untracked-files=no')!.trim_space()
}

// require_no_edits is the --strict check: scripts must not run on a hand-edited V.
fn require_no_edits(p Project) ! {
	edits := p.unsaved_edits()!
	if edits != '' {
		return error('${p.tree()} has unsaved edits (--strict):\n${edits}\nsave them with `vvm patch save` or drop them with `vvm patch reset`')
	}
}

// stale_reason says why the built V does not match `.v-version`, or '' when it does.
fn (p Project) stale_reason() !string {
	s := p.read_state() or { return 'V ${p.spec.ref} is not installed yet' }
	if !os.is_file(p.vexe()) {
		return 'the V binary is missing'
	}
	if s.ref != p.spec.ref || s.repo != p.spec.repo {
		return '${version_file} changed (${s.ref} -> ${p.spec.ref})'
	}
	if patches_key(s.patches) != patches_key(p.desired_patches()!) {
		return 'the patches changed'
	}
	if s.vc != p.spec.vc_for(os.user_os()) {
		return 'the `vc` pin changed'
	}
	return ''
}
