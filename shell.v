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

// write_shim (re)creates ~/.vvm/shims/v pointing at this vvm binary.
fn write_shim() ! {
	dir := shims_dir()
	os.mkdir_all(dir)!
	path := os.join_path(dir, 'v')
	os.write_file(path, '#!/bin/sh\n# Created by `vvm shellenv`: the project V where a .v-version is, the system V elsewhere.\nexec ${sh_quote(os.executable())} exec-v "$@"\n')!
	os.chmod(path, 0o755)!
}

fn init_script() !string {
	write_shim()!
	return 'export PATH=${sh_quote(shims_dir())}:"\$PATH"
vvm() {
	case "\$1" in
		activate|deactivate) eval "\$(command vvm "\$@")" ;;
		*) command vvm "\$@" ;;
	esac
}
'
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

fn activate_script() !string {
	p := load_project(os.getwd())!
	ensure_installed(p)!
	info('activated V ${p.spec.ref} for ${p.root}; `vvm deactivate` to leave')
	return '${deactivate_body()}export _VVM_OLD_PATH="\$PATH"
export VVM_ACTIVE=${sh_quote(p.root)}
export PATH=${sh_quote(p.tree())}:"\$PATH"
hash -r 2>/dev/null
'
}

fn deactivate_body() string {
	return 'if [ -n "\${_VVM_OLD_PATH+x}" ]; then export PATH="\$_VVM_OLD_PATH"; unset _VVM_OLD_PATH VVM_ACTIVE; hash -r 2>/dev/null; fi
'
}
