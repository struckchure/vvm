module main

import os

const vvm_version = '0.3.0'

const usage = 'vvm ${vvm_version}: a project-scoped V version manager

The project is the nearest directory with a .v-version. Its V is built from
the version and patches that file names, in ~/.vvm/projects/<project>-<hash>.

Usage:
  eval "$(vvm shellenv)"   add to ~/.zshrc or ~/.bashrc (PowerShell profile:
                           `vvm shellenv | Out-String | Invoke-Expression`): plain `v` uses the
                           project V inside a project and the system V elsewhere
  vvm activate             put this project\'s V first on PATH in this shell
  vvm deactivate           undo activate
  vvm <v args...>          run the project V, e.g. `vvm run main.v`, `vvm test .`
                           (installs or rebuilds it first when .v-version changed)
  vvm v <v args...>        same, for V commands vvm also uses (`vvm v install mod`)
  vvm install [version]    build the pinned V; with a version, pin it first
      --update             re-resolve a branch or tag to its newest commit
      --force              rebuild even when up to date
      --strict             fail if V\'s sources have unsaved edits (also `which`)
      --bootstrap=make     build with V\'s `make` (default)
      --bootstrap=host     build with the V on PATH (or VVM_HOST_V)
  vvm src                  print the path of the project V\'s sources, to edit them
  vvm rebuild              rebuild the project V with itself after editing them
      --prod               optimised build, as install and patch save make
                           (VVM_QUICK_BUILD=1 keeps those quick instead)
  vvm patch [list]         list the patches applied on top of the version
  vvm patch diff           show unsaved edits to V\'s sources
  vvm patch save <name>    save those edits as .v-patches/NNN-<name>.patch
  vvm patch save --into <file>
                           fold them into <file>, the last patch, instead
  vvm patch reset          drop unsaved edits
  vvm status               show the pinned version, commit and patches
  vvm which [--strict]     print the path of the project V
  vvm clean                delete the project V build
  -v, --verbose            stream build output

.v-version:
  # one version: a full commit hash, tag (0.4.8, weekly.2024.40) or branch
  49692e6f06996d96628682c156ac9aa5748f382b
  repo https://github.com/vlang/v        # optional: build from a fork
  patch tools/compiler-patches/x.patch    # optional, repeatable
Patches in .v-patches/*.patch are applied after the `patch` lines, by name.'

const own_commands = ['shellenv', 'activate', 'deactivate', 'exec-v', 'install', 'src', 'rebuild',
	'patch', 'status', 'which', 'clean', 'help']

fn main() {
	run_cli(os.args[1..]) or {
		eprintln('vvm: ${err.msg()}')
		exit(1)
	}
}

fn run_cli(argv []string) ! {
	if argv.len == 0 || argv[0] in ['help', '-h', '--help'] {
		println(usage)
		return
	}
	if argv[0] == '--version' {
		println('vvm ${vvm_version}')
		return
	}
	if argv[0] == 'v' {
		return exec_v(argv[1..])
	}
	if argv[0] == 'exec-v' {
		return exec_shim(argv[1..])
	}
	if argv[0] !in own_commands {
		return exec_v(argv)
	}
	mut flags := []string{}
	mut args := []string{}
	for a in argv[1..] {
		if a.starts_with('-') {
			flags << a
		} else {
			args << a
		}
	}
	verbose := '-v' in flags || '--verbose' in flags
	match argv[0] {
		'shellenv' {
			print(init_script(shell_from(flags)!)!)
		}
		'activate' {
			print(activate_script(shell_from(flags)!)!)
		}
		'deactivate' {
			print(deactivate_body(shell_from(flags)!))
		}
		'install' {
			mut opts := InstallOpts{
				update:  '--update' in flags
				force:   '--force' in flags
				verbose: verbose
			}
			for f in flags {
				if f.starts_with('--bootstrap=') {
					opts = InstallOpts{
						...opts
						bootstrap: bootstrap_from(f.all_after('='))!
					}
				} else if f !in ['--update', '--force', '--strict', '-v', '--verbose'] {
					return error('unknown flag ${f} for install')
				}
			}
			if f := os.getenv_opt('VVM_BOOTSTRAP') {
				if !flags.any(it.starts_with('--bootstrap=')) {
					opts = InstallOpts{
						...opts
						bootstrap: bootstrap_from(f)!
					}
				}
			}
			if args.len > 1 {
				return error('usage: vvm install [version]')
			}
			if args.len == 1 {
				pin(args[0])!
			}
			p := load_project(os.getwd())!
			install(p, opts)!
			if '--strict' in flags {
				require_no_edits(p)!
			}
		}
		'rebuild' {
			p := load_project(os.getwd())!
			installed_tree(p)!
			optimised := '--prod' in flags
			with_lock(p, fn [p, verbose, optimised] () ! {
				self_build(p, verbose, optimised)!
			})!
			info('rebuilt ${p.vexe()}')
		}
		'patch' {
			patch_cmd(load_project(os.getwd())!, args, flags, verbose)!
		}
		'status' {
			status(load_project(os.getwd())!)!
		}
		'src' {
			p := load_project(os.getwd())!
			ensure_installed(p)!
			println(p.tree())
		}
		'which' {
			p := load_project(os.getwd())!
			ensure_installed(p)!
			if '--strict' in flags {
				require_no_edits(p)!
			}
			println(p.vexe())
		}
		'clean' {
			p := load_project(os.getwd())!
			if os.is_dir(p.home()) {
				os.rmdir_all(p.home())!
				info('deleted ${p.home()}')
			}
		}
		else {}
	}
}

// pin writes the version into the nearest .v-version, or a new one in the working directory.
fn pin(ref string) ! {
	root := find_root(os.getwd()) or { os.getwd() }
	path := os.join_path(root, version_file)
	text := os.read_file(path) or { '' }
	os.write_file(path, with_ref(text, ref))!
	info('pinned V ${ref} in ${path}')
}

fn ensure_installed(p Project) ! {
	reason := p.stale_reason()!
	if reason == '' {
		return
	}
	info('${reason}; building the project V first')
	mut opts := InstallOpts{}
	if f := os.getenv_opt('VVM_BOOTSTRAP') {
		opts = InstallOpts{
			bootstrap: bootstrap_from(f)!
		}
	}
	with_lock(p, fn [p, opts] () ! {
		install_locked(p, opts)!
	})!
}

fn exec_v(args []string) ! {
	p := load_project(os.getwd())!
	ensure_installed(p)!
	exec_compiler(p.vexe(), args)!
}

fn status(p Project) ! {
	println('project  ${p.root}')
	println('version  ${p.spec.ref}')
	if p.spec.repo != default_repo {
		println('repo     ${p.spec.repo}')
	}
	reason := p.stale_reason()!
	if s := p.read_state() {
		println('built    ${s.commit} (${s.bootstrap})')
		for ps in s.patches {
			println('patch    ${ps.path}')
		}
		if os.is_dir(p.tree()) {
			dirty := git(p.tree(), 'status', '--porcelain', '--untracked-files=no') or { '' }
			if dirty.trim_space() != '' {
				println('edits    unsaved changes in ${p.tree()} (`vvm patch diff`)')
			}
		}
	}
	if reason == '' {
		println('state    up to date: ${p.vexe()}')
	} else {
		println('state    ${reason}; `vvm install` builds it')
	}
}
