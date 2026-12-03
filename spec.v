module main

import os

const version_file = '.v-version'
const patches_dir = '.v-patches'
const default_repo = 'https://github.com/vlang/v'

// VersionSpec is the parsed `.v-version` file.
//
//     # comments run to the end of the line
//     49692e6f06996d96628682c156ac9aa5748f382b   (a commit, tag or branch)
//     repo https://github.com/me/v               (optional, default vlang/v)
//     patch tools/compiler-patches/fix.patch     (optional, repeatable)
struct VersionSpec {
mut:
	ref     string
	repo    string = default_repo
	patches []string
}

fn parse_version_spec(text string) !VersionSpec {
	mut s := VersionSpec{}
	for i, raw in text.split_into_lines() {
		line := raw.all_before('#').trim_space()
		if line == '' {
			continue
		}
		fields := line.fields()
		match fields[0] {
			'repo', 'patch' {
				if fields.len != 2 {
					return error('${version_file}:${i + 1}: `${fields[0]}` takes one value')
				}
				if fields[0] == 'repo' {
					s.repo = fields[1]
				} else {
					s.patches << fields[1]
				}
			}
			else {
				if fields.len != 1 {
					return error('${version_file}:${i + 1}: unknown directive `${fields[0]}`')
				}
				if s.ref != '' {
					return error('${version_file}:${i + 1}: second version `${line}`; the file names one')
				}
				s.ref = line
			}
		}
	}
	if s.ref == '' {
		return error('${version_file} names no V version')
	}
	return s
}

// with_ref returns the file text with its version line replaced (or added
// first), keeping comments and directives.
fn with_ref(text string, ref string) string {
	mut lines := text.split_into_lines()
	for i, raw in lines {
		line := raw.all_before('#').trim_space()
		if line == '' {
			continue
		}
		first := line.fields()[0]
		if first !in ['repo', 'patch'] {
			comment := if raw.contains('#') { ' #' + raw.all_after('#') } else { '' }
			lines[i] = ref + comment
			return lines.join('\n') + '\n'
		}
	}
	lines.insert(0, ref)
	return lines.join('\n') + '\n'
}

// find_root returns the nearest directory, from start upwards, holding a `.v-version`.
fn find_root(start string) ?string {
	mut dir := os.real_path(start)
	for {
		if os.is_file(os.join_path(dir, version_file)) {
			return dir
		}
		parent := os.dir(dir)
		if parent == dir || parent == '' {
			return none
		}
		dir = parent
	}
	return none
}

fn is_full_sha(ref string) bool {
	if ref.len != 40 {
		return false
	}
	for c in ref {
		if !((c >= `0` && c <= `9`) || (c >= `a` && c <= `f`)) {
			return false
		}
	}
	return true
}
