module main

import os

// Shell integration, two ways:
//
// - Shims (like rbenv/asdf): `eval "$(vvm shellenv)"` puts ~/.vvm/shims first on
//   PATH. Its `v` runs `vvm exec-v`, which uses the project V when a
//   .v-version is found from the working directory up (building it if
//   needed), and the system V otherwise. So plain `v run x.v` picks the
//   right V in every directory, with no activation step.
// - Activation (like virtualenv): `vvm activate` puts this project's V first
//   on PATH for the current shell until `vvm deactivate`. The shell function
//   that `vvm shellenv` defines evals the output, so no `eval` is needed.

fn vvm_home() string {
	return os.getenv_opt('VVM_HOME') or { os.join_path(os.home_dir(), '.vvm') }
}

fn shims_dir() string {
	return os.join_path(vvm_home(), 'shims')
}

fn sh_quote(s string) string {
	return "'" + s.replace("'", "'\\''") + "'"
}

enum Shell {
	sh   // POSIX: zsh, bash, Git Bash
	pwsh // PowerShell
}

fn shell_from(flags []string) !Shell {
	for f in flags {
		if f.starts_with('--shell=') {
			return match f.all_after('=') {
				'sh', 'bash', 'zsh' { Shell.sh }
				'pwsh', 'powershell' { Shell.pwsh }
				else { error('unknown shell `${f.all_after('=')}`; use sh or pwsh') }
			}
		}
	}
	return if os.user_os() == 'windows' { Shell.pwsh } else { Shell.sh }
}

// sh_path spells a path for a POSIX shell. On Windows that is Git Bash or
// MSYS2, whose PATH uses `:` between entries and `/c/Users/...` paths.
fn sh_path(path string) string {
	if os.user_os() != 'windows' {
		return path
	}
	p := path.replace('\\', '/')
	if p.len >= 2 && p[1] == `:` {
		return '/' + p[..1].to_lower() + p[2..]
	}
	return p
}

fn ps_quote(s string) string {
	return "'" + s.replace("'", "''") + "'"
}

// write_shims (re)creates the `v` shims in ~/.vvm/shims, pointing at this vvm
// binary: a POSIX script everywhere, and `v.cmd` on Windows for cmd and PowerShell.
fn write_shims() ! {
	dir := shims_dir()
	os.mkdir_all(dir)!
	exe := os.executable()
	note := 'Created by `vvm shellenv`: the project V where a .v-version is, the system V elsewhere.'
	path := os.join_path(dir, 'v')
	os.write_file(path, '#!/bin/sh\n# ${note}\nexec ${sh_quote(sh_path(exe))} exec-v "$@"\n')!
	os.chmod(path, 0o755)!
	if os.user_os() == 'windows' {
		os.write_file(os.join_path(dir, 'v.cmd'), '@echo off\r\nrem ${note}\r\n"${exe}" exec-v %*\r\n')!
	}
}

fn init_script(shell Shell) !string {
	write_shims()!
	exe := os.executable()
	return match shell {
		.sh {
			'export PATH=${sh_quote(sh_path(shims_dir()))}:"\$PATH"
vvm() {
	case "\$1" in
		activate|deactivate) eval "\$(command vvm "\$@" --shell=sh)" ;;
		*) command vvm "\$@" ;;
	esac
}
'
		}
		.pwsh {
			'\$env:PATH = ${ps_quote(shims_dir() + os.path_delimiter)} + \$env:PATH
function vvm {
	if (\$args.Count -gt 0 -and (\$args[0] -eq "activate" -or \$args[0] -eq "deactivate")) {
		(& ${ps_quote(exe)} @args --shell=pwsh) -join "`n" | Invoke-Expression
	} else {
		& ${ps_quote(exe)} @args
	}
}
'
		}
	}
}

// system_v finds the first `v` on PATH that is neither a vvm shim nor a vvm build.
fn system_v() !string {
	if env := os.getenv_opt('VVM_HOST_V') {
		return env
	}
	shims := os.real_path(shims_dir())
	for dir in os.getenv('PATH').split(os.path_delimiter) {
		if dir == '' || os.real_path(dir) == shims
			|| dir.contains('${os.path_separator}.vvm${os.path_separator}') {
			continue
		}
		path := os.join_path(dir, exe_name('v'))
		if os.is_file(path) && os.is_executable(path) {
			return path
		}
	}
	return error('no system V on PATH (outside ${shims_dir()}); set VVM_HOST_V or add a .v-version')
}

// exec_shim is what the `v` shim runs.
fn exec_shim(args []string) ! {
	if _ := find_root(os.getwd()) {
		return exec_v(args)
	}
	exec_compiler(system_v()!, args)!
}

fn activate_script(shell Shell) !string {
	p := load_project(os.getwd())!
	ensure_installed(p)!
	info('activated V ${p.spec.ref} for ${p.root}; `vvm deactivate` to leave')
	return match shell {
		.sh {
			'${deactivate_body(shell)}export _VVM_OLD_PATH="\$PATH"
export VVM_ACTIVE=${sh_quote(p.root)}
export PATH=${sh_quote(sh_path(p.tree()))}:"\$PATH"
hash -r 2>/dev/null
'
		}
		.pwsh {
			'${deactivate_body(shell)}\$env:_VVM_OLD_PATH = \$env:PATH
\$env:VVM_ACTIVE = ${ps_quote(p.root)}
\$env:PATH = ${ps_quote(p.tree() + os.path_delimiter)} + \$env:PATH
'
		}
	}
}

fn deactivate_body(shell Shell) string {
	return match shell {
		.sh {
			'if [ -n "\${_VVM_OLD_PATH+x}" ]; then export PATH="\$_VVM_OLD_PATH"; unset _VVM_OLD_PATH VVM_ACTIVE; hash -r 2>/dev/null; fi
'
		}
		.pwsh {
			'if (Test-Path Env:_VVM_OLD_PATH) { \$env:PATH = \$env:_VVM_OLD_PATH; Remove-Item Env:_VVM_OLD_PATH, Env:VVM_ACTIVE -ErrorAction SilentlyContinue }
'
		}
	}
}
