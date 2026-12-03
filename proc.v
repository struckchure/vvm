module main

import os
import time

// clean_env drops variables that would make a child git or V act on
// something other than the tree we point it at.
fn clean_env() map[string]string {
	mut env := os.environ()
	for key in ['VFLAGS', 'VEXE', 'VROOT', 'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE'] {
		env.delete(key)
	}
	env['GIT_TERMINAL_PROMPT'] = '0'
	return env
}

struct RunOpts {
	cwd     string
	log     string // append all output here when set
	echo    bool   // also stream output to stderr
	capture bool = true
}

// run executes argv without a shell and returns its combined output.
fn run(args []string, opts RunOpts) !string {
	mut p := os.new_process(args[0])
	p.set_args(args[1..])
	if opts.cwd != '' {
		p.set_work_folder(opts.cwd)
	}
	p.set_environment(clean_env())
	p.set_redirect_stdio_merged()
	mut logf := if opts.log != '' { os.open_append(opts.log)! } else { os.File{} }
	defer {
		if opts.log != '' {
			logf.close()
		}
	}
	if opts.log != '' {
		logf.writeln('\n$ ${args.join(' ')}  (in ${opts.cwd})')!
	}
	p.run()
	mut out := []u8{}
	for {
		block := p.stdout_read()
		if block != '' {
			if opts.log != '' {
				logf.write_string(block)!
			}
			if opts.echo {
				eprint(block)
			}
			if opts.capture {
				out << block.bytes()
			}
			continue
		}
		if !p.is_alive() {
			break
		}
		time.sleep(10 * time.millisecond)
	}
	p.wait()
	// Whatever arrived between the last read and exit.
	for {
		block := p.stdout_read()
		if block == '' {
			break
		}
		if opts.log != '' {
			logf.write_string(block)!
		}
		if opts.echo {
			eprint(block)
		}
		if opts.capture {
			out << block.bytes()
		}
	}
	code := p.code
	p.close()
	text := out.bytestr()
	if code != 0 {
		return error_with_code('`${args.join(' ')}` failed with exit code ${code}\n${text.trim_space()}',
			code)
	}
	return text
}

fn git(cwd string, args ...string) !string {
	mut argv := ['git', '-c', 'core.hooksPath=/dev/null', '-c', 'advice.detachedHead=false']
	argv << args
	return run(argv, cwd: cwd)
}

fn info(msg string) {
	eprintln('vvm: ${msg}')
}

fn tail(path string, n int) string {
	lines := (os.read_file(path) or { return '' }).split_into_lines()
	start := if lines.len > n { lines.len - n } else { 0 }
	return lines[start..].join('\n')
}

// exec_compiler replaces vvm with the V at vexe. V locates its vlib and
// tools through VEXE, which a V-built program such as vvm inherits pointing
// at the V that built it, so set it to the V being run.
fn exec_compiler(vexe string, args []string) ! {
	os.setenv('VEXE', vexe, true)
	os.unsetenv('VROOT')
	$if windows {
		// Windows has no exec: _execvp starts a new process and returns to the
		// shell at once. Run V with this console and pass on its exit code.
		mut p := os.new_process(vexe)
		p.set_args(args)
		p.run()
		p.wait()
		code := p.code
		p.close()
		exit(code)
	} $else {
		os.execvp(vexe, args)!
	}
}
