module main

import os

enum Bootstrap {
	make // V's own `make`: C snapshot (vlang/vc) -> v1 -> v2 -> v, plus the TCC bundle
	host // an existing V (VVM_HOST_V, or `v` on PATH) builds cmd/v, then v rebuilds itself
}

struct InstallOpts {
	update    bool // re-resolve a branch or tag even if it was resolved before
	force     bool // rebuild even when up to date
	verbose   bool // stream build output
	bootstrap Bootstrap = .make
}

fn bootstrap_from(name string) !Bootstrap {
	return match name {
		'', 'make' { Bootstrap.make }
		'host' { Bootstrap.host }
		else { error('unknown bootstrap `${name}`; use make or host') }
	}
}

// with_lock runs f while holding the project's build lock, so two vvm calls never build the same tree.
fn with_lock(p Project, f fn () !) ! {
	os.mkdir_all(p.home())!
	os.write_file(os.join_path(p.home(), 'project'), p.root + '\n')!
	lock_dir := os.join_path(p.home(), 'lock')
	pid_file := os.join_path(lock_dir, 'pid')
	os.mkdir(lock_dir) or {
		// An interrupted vvm (Ctrl-C) leaves its lock; take it over once its process is gone.
		owner := (os.read_file(pid_file) or { '' }).trim_space().int()
		if owner > 0 && process_alive(owner) {
			return error('another vvm (pid ${owner}) is building V here; wait for it, or remove ${lock_dir} if it is stuck')
		}
		info('removing a stale lock left by an interrupted vvm')
		os.rmdir_all(lock_dir)!
		os.mkdir(lock_dir) or { return error('another vvm just took ${lock_dir}') }
	}
	defer {
		os.rmdir_all(lock_dir) or {}
	}
	os.write_file(pid_file, os.getpid().str())!
	f()!
}

fn C.kill(pid int, sig int) int

fn process_alive(pid int) bool {
	$if windows {
		res := os.exec(['tasklist', '/FI', 'PID eq ${pid}', '/NH', '/FO', 'CSV'])
		return res.exit_code != 0 || res.output.contains('"${pid}"')
	} $else {
		return C.kill(pid, 0) == 0 || C.errno == C.EPERM
	}
}

fn ensure_clean(tree string) ! {
	// V's sources here may hold your own edits to V.
	dirty := git(tree, 'status', '--porcelain', '--untracked-files=no')!.trim_space()
	if dirty != '' {
		return error('${tree} has unsaved edits:\n${dirty}\nsave them with `vvm patch save <name>` or drop them with `vvm patch reset`')
	}
}

// resolve fetches the version into the tree and returns its commit.
fn resolve(p Project, tree string, opts InstallOpts) !string {
	ref := p.spec.ref
	if is_full_sha(ref) {
		if _ := git(tree, 'cat-file', '-e', '${ref}^{commit}') {
			return ref
		}
	} else if !opts.update {
		// A branch stays at the commit it was first resolved to until `install --update`.
		if s := p.read_state() {
			if s.ref == ref && s.repo == p.spec.repo && s.commit != '' {
				if _ := git(tree, 'cat-file', '-e', '${s.commit}^{commit}') {
					return s.commit
				}
			}
		}
	}
	info('fetching ${ref} from ${p.spec.repo}')
	git(tree, 'fetch', '--quiet', '--depth=1', '--no-tags', 'origin', ref) or {
		hint := if ref.len < 40 && ref.len >= 7 && is_full_sha(ref + '0'.repeat(40 - ref.len)) {
			'\nshort commit hashes cannot be fetched; write the full 40-character hash'
		} else {
			''
		}
		return error('cannot fetch `${ref}`: ${err}${hint}')
	}
	return git(tree, 'rev-parse', 'FETCH_HEAD')!.trim_space()
}

fn apply_patches(p Project, tree string) ![]PatchState {
	patches := p.desired_patches()!
	for ps in patches {
		path := os.join_path(p.root, ps.path)
		git(tree, 'apply', '--index', '--whitespace=nowarn', path) or {
			return error('patch ${ps.path} does not apply to V ${p.spec.ref}:\n${err}')
		}
		commit_tree(tree, 'vvm patch: ${ps.path}')!
	}
	return patches
}

fn commit_tree(tree string, msg string) ! {
	git(tree, '-c', 'user.name=vvm', '-c', 'user.email=vvm@localhost', 'commit', '--quiet',
		'--no-verify', '--allow-empty', '-m', msg)!
}

fn install(p Project, opts InstallOpts) ! {
	if !opts.force {
		reason := p.stale_reason()!
		if reason == '' {
			info('V ${p.spec.ref} is already installed (${p.vexe()})')
			return
		}
		info('${reason}; building')
	}
	with_lock(p, fn [p, opts] () ! {
		install_locked(p, opts)!
	})!
}

fn install_locked(p Project, opts InstallOpts) ! {
	tree := p.tree()
	if !os.is_dir(os.join_path(tree, '.git')) {
		os.mkdir_all(tree)!
		git(tree, 'init', '--quiet')!
		git(tree, 'remote', 'add', 'origin', p.spec.repo)!
	} else {
		ensure_clean(tree)!
		git(tree, 'remote', 'set-url', 'origin', p.spec.repo)!
	}
	commit := resolve(p, tree, opts)!
	// Built files are ignored by V's .gitignore, so `clean` without -x keeps
	// vc/ and thirdparty/tcc/ and the next build does not download them again.
	git(tree, 'checkout', '--quiet', '--force', '--detach', commit)!
	git(tree, 'clean', '-fdq')!
	patches := apply_patches(p, tree)!
	os.rm(p.state_path()) or {}
	build(p, commit, opts)!
	p.write_state(State{
		ref:       p.spec.ref
		repo:      p.spec.repo
		commit:    commit
		patches:   patches
		bootstrap: opts.bootstrap.str()
		vc:        p.spec.vc_for(os.user_os())
	})!
	version := run([p.vexe(), 'version'], cwd: tree)!.trim_space()
	info('installed ${version}${patch_note(patches)} at ${p.vexe()}')
}

fn patch_note(ps []PatchState) string {
	return match ps.len {
		0 { '' }
		1 { ' + 1 patch' }
		else { ' + ${ps.len} patches' }
	}
}

fn build(p Project, commit string, opts InstallOpts) ! {
	tree := p.tree()
	log := p.log_path()
	os.write_file(log, '')!
	ro := RunOpts{
		cwd:     tree
		log:     log
		echo:    opts.verbose
		capture: false
	}
	info('building V (${opts.bootstrap}), log: ${log}')
	match opts.bootstrap {
		.make {
			// `make` alone pulls the newest C snapshot and TCC, and today's
			// snapshot cannot build an older V. Pin the snapshot made from
			// this commit, then build with `local=1` so make leaves it alone.
			prepare_vc(tree, commit, p.spec.vc_for(os.user_os()), log)!
			has_tcc := os.is_dir(os.join_path(tree, 'thirdparty', 'tcc', '.git'))
			$if windows {
				// V's Windows build script: makev.bat, or make.bat before V renamed it.
				// `--local` builds from vc/v_win.c as checked out and skips fetching
				// TCC, so vvm clones V's prebuilt TCC first. By full path: cmd need
				// not search the working directory, and the script pushd's to its own.
				script := windows_build_script(tree)!
				if !has_tcc {
					branch := match os.getenv('PROCESSOR_ARCHITECTURE').to_upper() {
						'X86' { 'thirdparty-windows-i386' }
						'ARM64' { 'thirdparty-windows-arm64' }
						else { 'thirdparty-windows-amd64' }
					}
					info("cloning V's prebuilt TCC (vlang/tccbin ${branch})")
					tcc := os.join_path(tree, 'thirdparty', 'tcc')
					os.rmdir_all(tcc) or {}
					git(tree, 'clone', '--quiet', '--filter=blob:none', '--single-branch',
						'--branch', branch, 'https://github.com/vlang/tccbin', tcc)!
					// The bundle from the pinned V's time, as with the C snapshot:
					// an older V does not build with today's headers.
					when := git(tree, 'log', '-1', '--format=%ct', commit)!.trim_space()
					dated := git(tcc, 'rev-list', '-1', '--before=@${when}', 'HEAD')!.trim_space()
					if dated != '' {
						git(tcc, 'checkout', '--quiet', '--detach', dated)!
						info('using TCC ${dated[..10]} (newest before ${commit[..10]})')
					}
				}
				run(['cmd', '/c', script, '--local'], ro) or { return build_failed(log, err) }
			} $else {
				if !has_tcc {
					run(['make', 'fresh_tcc'], ro) or { return build_failed(log, err) }
				}
				run(['make', 'local=1'], ro) or { return build_failed(log, err) }
			}
		}
		.host {
			host := host_v()!
			v2 := os.join_path(tree, exe_name('v2'))
			run([host, '-o', v2, 'cmd/v'], ro) or { return build_failed(log, err) }
			run([v2, '-o', p.vexe(), 'cmd/v'], ro) or { return build_failed(log, err) }
			os.rm(v2) or {}
		}
	}
	if !os.is_file(p.vexe()) {
		return error('the build finished but left no ${p.vexe()}; see ${log}')
	}
	// The bootstrap leaves a TCC-built V; replace it with an optimised one.
	self_build(p, opts.verbose, true)!
}

// self_build rebuilds the tree's V with itself. An optimised build (`-prod`,
// with the system C compiler) takes a few minutes and makes the compiler
// several times faster than V's default TCC build; installs and saved patches
// use it. A quick build is for trying edits to V's sources.
fn self_build(p Project, verbose bool, optimised bool) ! {
	tree := p.tree()
	log := p.log_path()
	os.write_file(log, '')!
	next := os.join_path(tree, exe_name('v.vvm-next'))
	ro := RunOpts{
		cwd:     tree
		log:     log
		echo:    verbose
		capture: false
	}
	if optimised && os.getenv('VVM_QUICK_BUILD') != '1' {
		info('rebuilding V with itself, optimised (a few minutes), log: ${log}')
		if _ := run([p.vexe(), '-prod', '-o', next, 'cmd/v'], ro) {
			os.mv(next, p.vexe())!
			return
		}
		info('the optimised build failed (see ${log}); falling back to a quick build')
		os.rm(next) or {}
	} else {
		info('rebuilding V with itself, log: ${log}')
	}
	run([p.vexe(), '-o', next, 'cmd/v'], ro) or { return build_failed(log, err) }
	os.mv(next, p.vexe())!
}

const vc_repo = 'https://github.com/vlang/vc'

// prepare_vc checks out, in <tree>/vc, the vlang/vc snapshot pinned by a `vc`
// line, or else the one generated from `commit` (each vc commit message names
// its V commit), or else the newest snapshot before it, e.g. for a fork's commit.
fn prepare_vc(tree string, commit string, pinned string, log string) ! {
	vc := os.join_path(tree, 'vc')
	if os.is_dir(os.join_path(vc, '.git')) {
		info('updating the V C snapshots (vlang/vc)')
		git(vc, 'fetch', '--quiet', 'origin')!
	} else {
		info('cloning the V C snapshots (vlang/vc)')
		os.rmdir_all(vc) or {}
		git(tree, 'clone', '--quiet', '--filter=blob:none', '--no-checkout', vc_repo, 'vc')!
	}
	mut snap := pinned
	if snap != '' {
		if _ := git(vc, 'cat-file', '-e', '${snap}^{commit}') {
		} else {
			git(vc, 'fetch', '--quiet', 'origin', snap) or {
				return error('cannot fetch the pinned vlang/vc commit ${snap}: ${err}')
			}
		}
	} else {
		snap = git(vc, 'log', 'origin/master', '-1', '--format=%H', '--fixed-strings',
			'--grep=${commit}')!.trim_space()
	}
	how := if pinned != '' {
		'pinned in ${version_file}'
	} else if snap != '' {
		'generated from ${commit[..10]}'
	} else {
		'newest before ${commit[..10]}'
	}
	if snap == '' {
		when := git(tree, 'log', '-1', '--format=%ct', commit)!.trim_space()
		snap = git(vc, 'rev-list', '-1', '--before=@${when}', 'origin/master')!.trim_space()
	}
	if snap == '' {
		return error('vlang/vc has no C snapshot for V ${commit}; try --bootstrap=host')
	}
	git(vc, 'checkout', '--quiet', '--force', '--detach', snap)!
	git(vc, 'clean', '-xfdq')!
	mut f := os.open_append(log)!
	f.writeln('vvm: vc ${snap} (${how})')!
	f.close()
	info('using C snapshot ${snap[..10]} (${how})')
}

fn windows_build_script(tree string) !string {
	for name in ['makev.bat', 'make.bat'] {
		path := os.join_path(tree, name)
		if os.is_file(path) {
			return path
		}
	}
	return error('${tree} has neither makev.bat nor make.bat; try --bootstrap=host')
}

fn build_failed(log string, err IError) IError {
	return error('building V failed (${err.msg().all_before('\n')})\n--- last lines of ${log} ---\n${tail(log, 40)}')
}

fn host_v() !string {
	return system_v()
}
