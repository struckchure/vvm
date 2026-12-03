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
//     vc aaf7a08c4a3186b43bb827c01d7acb370d6539fd (optional: the vlang/vc C
//     vc windows 99533a7cecef5d59f7bf01ee5034f24b759ce294  snapshot to bootstrap
//                                                 from, for all or one OS)
struct VersionSpec {
mut:
	ref     string
	repo    string = default_repo
	patches []string
	vc      map[string]string // OS name, or '' for every OS -> vlang/vc commit
}

const vc_oses = ['linux', 'macos', 'windows', 'freebsd', 'openbsd', 'netbsd']

// vc_for returns the pinned C snapshot for an OS (os.user_os() names), or ''.
fn (s VersionSpec) vc_for(os_name string) string {
	return s.vc[os_name] or { s.vc[''] or { '' } }
}

fn parse_version_spec(text string) !VersionSpec {
	mut s := VersionSpec{}
	mut seen_repo := false
	for i, raw in text.split_into_lines() {
		line := raw.all_before('#').trim_space()
		if line == '' {
			continue
		}
		fields := line.fields()
		match fields[0] {
			'vc' {
				if fields.len !in [2, 3] || (fields.len == 3 && fields[1] !in vc_oses) {
					return error('${version_file}:${i + 1}: write `vc <commit>` or `vc <os> <commit>`, with <os> one of ${vc_oses.join(', ')}')
				}
				key := if fields.len == 3 { fields[1] } else { '' }
				sha := fields[fields.len - 1]
				if !is_full_sha(sha) {
					return error('${version_file}:${i + 1}: `vc` takes a full 40-character vlang/vc commit')
				}
				if key in s.vc {
					return error('${version_file}:${i + 1}: a second `vc` line for ${if key == '' {
						'every OS'
					} else {
						key
					}}')
				}
				s.vc[key] = sha
			}
			'repo', 'patch' {
				if fields.len != 2 {
					return error('${version_file}:${i + 1}: `${fields[0]}` takes one value')
				}
				if fields[0] == 'repo' {
					if seen_repo {
						return error('${version_file}:${i + 1}: a second `repo` line; the file names one')
					}
					seen_repo = true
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
		if first !in ['repo', 'patch', 'vc'] {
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
