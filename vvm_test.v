module main

import os

fn test_parse_ref_only() {
	s := parse_version_spec('49692e6f06996d96628682c156ac9aa5748f382b\n')!
	assert s.ref == '49692e6f06996d96628682c156ac9aa5748f382b'
	assert s.repo == default_repo
	assert s.patches == []
}

fn test_parse_directives_and_comments() {
	s := parse_version_spec('# pin\nweekly.2024.40 # tag\nrepo https://example.com/v\npatch a.patch\npatch b.patch\n')!
	assert s.ref == 'weekly.2024.40'
	assert s.repo == 'https://example.com/v'
	assert s.patches == ['a.patch', 'b.patch']
}

fn test_parse_errors() {
	if _ := parse_version_spec('# nothing\n') {
		assert false
	}
	if _ := parse_version_spec('master\nmain\n') {
		assert false
	}
	if _ := parse_version_spec('master\npatch\n') {
		assert false
	}
}

fn test_with_ref_replaces_version_and_keeps_rest() {
	assert with_ref('', '0.4.8') == '0.4.8\n'
	assert with_ref('# c\nmaster # tip\npatch x.patch\n', 'abc') == '# c\nabc # tip\npatch x.patch\n'
	assert with_ref('patch x.patch\n', 'abc') == 'abc\npatch x.patch\n'
}

fn test_is_full_sha() {
	assert is_full_sha('49692e6f06996d96628682c156ac9aa5748f382b')
	assert !is_full_sha('49692e6')
	assert !is_full_sha('master')
}

fn test_find_root_and_patch_order() {
	root := os.join_path(os.vtmp_dir(), 'vvm_test_${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	os.mkdir_all(os.join_path(root, 'a', 'b'))!
	os.mkdir_all(os.join_path(root, patches_dir))!
	os.mkdir_all(os.join_path(root, 'tools'))!
	os.write_file(os.join_path(root, version_file), 'master\npatch tools/z.patch\n')!
	os.write_file(os.join_path(root, 'tools', 'z.patch'), 'z')!
	os.write_file(os.join_path(root, patches_dir, '002-b.patch'), 'b')!
	os.write_file(os.join_path(root, patches_dir, '001-a.patch'), 'a')!
	os.write_file(os.join_path(root, patches_dir, 'notes.txt'), '')!
	real := os.real_path(root)
	assert find_root(os.join_path(root, 'a', 'b'))? == real
	p := load_project(os.join_path(root, 'a'))!
	ps := p.desired_patches()!
	assert ps.map(it.path) == ['tools/z.patch', '.v-patches/001-a.patch', '.v-patches/002-b.patch']
	assert p.stale_reason()!.contains('not installed')
}

fn test_lock_released_after_error() {
	root := os.join_path(os.vtmp_dir(), 'vvm_lock_${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	os.mkdir_all(root)!
	os.setenv('VVM_HOME', os.join_path(root, 'home'), true)
	os.write_file(os.join_path(root, version_file), 'master\n')!
	p := load_project(root)!
	with_lock(p, fn () ! {
		return error('boom')
	}) or { assert err.msg() == 'boom' }
	assert !os.exists(os.join_path(p.home(), 'lock'))
}

fn test_stale_lock_is_taken_over() {
	root := os.join_path(os.vtmp_dir(), 'vvm_stale_${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	os.mkdir_all(root)!
	os.setenv('VVM_HOME', os.join_path(root, 'home'), true)
	os.write_file(os.join_path(root, version_file), 'master\n')!
	p := load_project(root)!
	assert p.home().starts_with(os.join_path(root, 'home', 'projects', 'vvm_stale_'))
	os.mkdir_all(os.join_path(p.home(), 'lock'))!
	marker := os.join_path(root, 'ran')
	with_lock(p, fn [marker] () ! {
		os.write_file(marker, '')!
	})!
	assert os.exists(marker)
	assert !os.exists(os.join_path(p.home(), 'lock'))
}

fn test_parse_vc_pins() {
	s := parse_version_spec('master\nvc aaf7a08c4a3186b43bb827c01d7acb370d6539fd\nvc windows 99533a7cecef5d59f7bf01ee5034f24b759ce294\n')!
	assert s.vc_for('linux') == 'aaf7a08c4a3186b43bb827c01d7acb370d6539fd'
	assert s.vc_for('windows') == '99533a7cecef5d59f7bf01ee5034f24b759ce294'
	only_win := parse_version_spec('master\nvc windows 99533a7cecef5d59f7bf01ee5034f24b759ce294\n')!
	assert only_win.vc_for('macos') == ''
	for bad in ['master\nvc aaf7a08\n', 'master\nvc plan9 aaf7a08c4a3186b43bb827c01d7acb370d6539fd\n',
		'master\nvc aaf7a08c4a3186b43bb827c01d7acb370d6539fd\nvc aaf7a08c4a3186b43bb827c01d7acb370d6539fd\n'] {
		if _ := parse_version_spec(bad) {
			assert false, bad
		}
	}
	assert with_ref('vc aaf7a08c4a3186b43bb827c01d7acb370d6539fd\nmaster\n', 'x') == 'vc aaf7a08c4a3186b43bb827c01d7acb370d6539fd\nx\n'
}

fn test_sh_path() {
	$if windows {
		assert sh_path('C:\\Users\\me\\.vvm\\shims') == '/c/Users/me/.vvm/shims'
	} $else {
		assert sh_path('/home/me/.vvm/shims') == '/home/me/.vvm/shims'
	}
}

fn test_second_repo_is_an_error() {
	if _ := parse_version_spec('master\nrepo https://a.example/v\nrepo https://b.example/v\n') {
		assert false
	}
}
