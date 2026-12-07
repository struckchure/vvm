module main

import os

// Patch workflow: edit V's sources in `vvm src`, try them with `vvm rebuild`
// and `vvm run ...`, then `vvm patch save <name>` writes
// `.v-patches/NNN-<name>.patch` and commits it in the tree, so the next
// patch is a diff against this one.

fn installed_tree(p Project) !string {
	reason := p.stale_reason()!
	if reason != '' {
		return error('${reason}; run `vvm install` first')
	}
	return p.tree()
}

fn patch_name(name string) !string {
	base := name.trim_string_right('.patch')
	if base == '' {
		return error('give the patch a name: `vvm patch save <name>`')
	}
	for c in base {
		if !(c.is_alnum() || c in [`-`, `_`, `.`]) {
			return error('patch names use letters, digits, `-`, `_` and `.`: ${name}')
		}
	}
	return base
}

fn next_patch_path(dir string, name string) !string {
	count := if os.is_dir(dir) { os.ls(dir)!.filter(it.ends_with('.patch')).len } else { 0 }
	return os.join_path(dir, '${count + 1:03}-${name}.patch')
}

fn patch_save(p Project, name string, verbose bool) ! {
	base := patch_name(name)!
	tree := installed_tree(p)!
	with_lock(p, fn [p, base, tree, verbose] () ! {
		// New, unignored files count too; build outputs are ignored by V's .gitignore.
		git(tree, 'add', '--all')!
		stat := git(tree, 'diff', '--cached', '--stat', 'HEAD')!.trim_right('\n')
		if stat == '' {
			return error('no edits in ${tree} to save')
		}
		diff := git(tree, 'diff', '--cached', '--binary', '--no-color', '--no-ext-diff', 'HEAD')!
		dir := os.join_path(p.root, patches_dir)
		os.mkdir_all(dir)!
		path := next_patch_path(dir, base)!
		os.write_file(path, diff)!
		commit_tree(tree, 'vvm patch: ${p.rel(path)}')!
		eprintln(stat)
		info('saved ${p.rel(path)}')
		self_build(p, verbose, true)!
		mut s := p.read_state() or { return error('lost ${p.state_path()}') }
		p.write_state(State{
			...s
			patches: p.desired_patches()!
		})!
	})!
}

// patch_fold rewrites the last patch as the full diff from the commit before it,
// unsaved edits included, so a project can keep one cumulative patch file.
fn patch_fold(p Project, file string, verbose bool) ! {
	tree := installed_tree(p)!
	patches := p.desired_patches()!
	path := os.real_path(os.join_path(p.root, file))
	target := p.rel(path)
	if patches.len == 0 || patches.last().path != target {
		return error('--into takes the last patch, applied after the others (`vvm patch list`); ${file} is not it')
	}
	with_lock(p, fn [p, tree, path, target, verbose] () ! {
		head := git(tree, 'log', '-1', '--format=%s', 'HEAD')!.trim_space()
		if head != 'vvm patch: ${target}' {
			return error('${tree} is not at the commit of ${target}; run `vvm install`')
		}
		git(tree, 'add', '--all')!
		stat := git(tree, 'diff', '--cached', '--stat', 'HEAD')!.trim_right('\n')
		if stat == '' {
			return error('no edits in ${tree} to save')
		}
		diff := git(tree, 'diff', '--cached', '--binary', '--no-color', '--no-ext-diff', 'HEAD~1')!
		os.write_file(path, diff)!
		git(tree, '-c', 'user.name=vvm', '-c', 'user.email=vvm@localhost', 'commit', '--quiet',
			'--no-verify', '--amend', '--no-edit')!
		eprintln(stat)
		info('folded the edits into ${target}')
		self_build(p, verbose, true)!
		s := p.read_state() or { return error('lost ${p.state_path()}') }
		p.write_state(State{
			...s
			patches: p.desired_patches()!
		})!
	})!
}

fn patch_cmd(p Project, args []string, flags []string, verbose bool) ! {
	sub := if args.len > 0 { args[0] } else { 'list' }
	match sub {
		'save' {
			if args.len != 2 {
				return error('usage: vvm patch save <name>, or vvm patch save --into <file>')
			}
			if '--into' in flags {
				patch_fold(p, args[1], verbose)!
			} else {
				patch_save(p, args[1], verbose)!
			}
		}
		'diff' {
			tree := installed_tree(p)!
			print(git(tree, 'diff', '--no-color', 'HEAD')!)
		}
		'reset' {
			tree := installed_tree(p)!
			git(tree, 'reset', '--quiet', '--hard', 'HEAD')!
			git(tree, 'clean', '-fdq')!
			info('dropped unsaved edits in ${tree}; run `vvm rebuild` if you built them')
		}
		'list' {
			ps := p.desired_patches()!
			if ps.len == 0 {
				println('no patches (add `patch <file>` lines to ${version_file} or files to ${patches_dir}/)')
			}
			for it in ps {
				println(it.path)
			}
		}
		else {
			return error('unknown `vvm patch ${sub}`; use list, diff, save <name> or reset')
		}
	}
}
