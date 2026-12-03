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
		self_build(p, verbose)!
		mut s := p.read_state() or { return error('lost ${p.state_path()}') }
		p.write_state(State{
			...s
			patches: p.desired_patches()!
		})!
	})!
}

fn patch_cmd(p Project, args []string, verbose bool) ! {
	sub := if args.len > 0 { args[0] } else { 'list' }
	match sub {
		'save' {
			if args.len != 2 {
				return error('usage: vvm patch save <name>')
			}
			patch_save(p, args[1], verbose)!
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
