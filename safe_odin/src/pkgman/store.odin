package pkgman

import "core:crypto/sha2"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

// `~/.odin/cache` layout:
//   git/<sha256 of url>.git   bare clones
//   pkg/<sha256 of tree>/     immutable, content-addressed package sources
//   origin/<sha256>           for a url and commit: the tree it was found to contain
//   build/<key>.*             compiler outputs, owned by the `cache` package
cache_root :: proc() -> string {
	if dir := os.get_env("ODIN_CACHE_DIR", context.allocator); dir != "" { return dir }
	home, err := os.user_home_dir(context.allocator)
	if err != nil || home == "" { home = "." }
	return strings.concatenate({home, "/.odin/cache"})
}

@(private)
sha256_text :: proc(s: string) -> string {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx, transmute([]byte)s)
	sum: [32]byte
	sha2.final(&ctx, sum[:])
	return string(hex.encode(sum[:]))
}

// Hash of a source tree: sorted relative paths, entry kinds, sizes and contents.
hash_tree :: proc(dir: string) -> (sum: string, ok: bool) {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	hash_directory(&ctx, dir, "") or_return
	out: [32]byte
	sha2.final(&ctx, out[:])
	return string(hex.encode(out[:])), true
}

@(private)
hash_directory :: proc(ctx: ^sha2.Context_256, dir, rel: string) -> bool {
	infos, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil { return false }
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool { return a.name < b.name })
	for info in infos {
		full := strings.concatenate({dir, "/", info.name})
		name := strings.concatenate({rel, info.name})
		feed :: proc(ctx: ^sha2.Context_256, s: string) { sha2.update(ctx, transmute([]byte)s) }
		#partial switch info.type {
		case .Directory:
			feed(ctx, fmt.tprintf("dir %s\x00", name))
			hash_directory(ctx, full, strings.concatenate({name, "/"})) or_return
		case .Symlink:
			target, link_err := os.read_link(full, context.allocator)
			if link_err != nil { return false }
			feed(ctx, fmt.tprintf("link %s\x00%s\x00", name, target))
		case:
			data, read_err := os.read_entire_file(full, context.allocator)
			if read_err != nil { return false }
			feed(ctx, fmt.tprintf("file %s\x00%d\x00", name, len(data)))
			sha2.update(ctx, data)
		}
	}
	return true
}

@(private)
git :: proc(args: ..string) -> (out: string, err: string) {
	command: [dynamic]string
	append(&command, "git", "-c", "core.autocrlf=false", "-c", "advice.detachedHead=false")
	append(&command, ..args)
	// Run from a git hook, the compiler inherits variables that point git at the user's repository.
	env: [dynamic]string
	all, env_err := os.environ(context.allocator)
	if env_err != nil { return "", "cannot read the environment" }
	for v in all {
		switch v[:max(strings.index_byte(v, '='), 0)] {
		case "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX", "GIT_COMMON_DIR", "GIT_NAMESPACE", "GIT_OBJECT_DIRECTORY",
		     "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_SHALLOW_FILE", "GIT_GRAFT_FILE", "GIT_REPLACE_REF_BASE", "GIT_IMPLICIT_WORK_TREE":
		case: append(&env, v)
		}
	}
	state, stdout, stderr, exec_err := os.process_exec({command = command[:], env = env[:]}, context.allocator)
	if exec_err != nil { return "", "could not run `git`; is it installed?" }
	if !state.success {
		text := strings.trim_space(string(stderr))
		return "", text if text != "" else "git failed"
	}
	return strings.trim_space(string(stdout)), ""
}

// `scheme://...`, an absolute path, or ssh's `host:path`.
@(private)
is_absolute_url :: proc(url: string) -> bool {
	if strings.contains(url, "://") || strings.has_prefix(url, "/") || strings.has_prefix(url, "\\") { return true }
	colon := strings.index_byte(url, ':')
	return colon > 0 && strings.index_any(url[:colon], "/\\") < 0
}

// Clones or refreshes `url`, resolves `rev` and exports that commit into the content store.
fetch_git :: proc(url, rev: string, refresh: bool) -> (locked: Locked, err: string) {
	if strings.has_prefix(url, "-") || strings.has_prefix(rev, "-") {
		return {}, "a git url or revision may not start with `-`"
	}
	if !is_absolute_url(url) {
		return {}, "a git url has to be absolute: a relative one means something else in every directory"
	}
	root := cache_root()
	repo := fmt.aprintf("%s/git/%s.git", root, sha256_text(url))
	fresh := false
	if !os.exists(repo) {
		if make_err := os.make_directory_all(fmt.aprintf("%s/git", root)); make_err != nil && make_err != .Exist {
			return {}, fmt.aprintf("cannot create `%s/git`", root)
		}
		staging := fmt.aprintf("%s.tmp%d", repo, os.get_pid())
		if _, e := git("clone", "--quiet", "--bare", "--", url, staging); e != "" {
			os.remove_all(staging)
			return {}, e
		}
		if os.rename(staging, repo) != nil && !os.exists(repo) {
			return {}, fmt.aprintf("cannot create `%s`", repo)
		}
		fresh = true
	}
	resolve :: proc(repo, rev: string) -> string {
		want := strings.concatenate({rev if rev != "" else "HEAD", "^{commit}"})
		commit, e := git("--git-dir", repo, "rev-parse", "--verify", "--quiet", "--end-of-options", want)
		return commit if e == "" else ""
	}
	commit := resolve(repo, rev)
	if !fresh && (refresh || commit == "") {
		if _, e := git("--git-dir", repo, "fetch", "--quiet", "--tags", "--force", "origin", "+refs/heads/*:refs/heads/*"); e != "" {
			return {}, e
		}
		commit = resolve(repo, rev)
	}
	if !is_hex(commit) { return {}, fmt.aprintf("revision `%s` not found in `%s`", rev if rev != "" else "HEAD", url) }

	store := fmt.aprintf("%s/pkg", root)
	if make_err := os.make_directory_all(store); make_err != nil && make_err != .Exist { return {}, fmt.aprintf("cannot create `%s`", store) }
	staging := fmt.aprintf("%s/tmp-%s-%d", store, commit, os.get_pid())
	os.remove_all(staging)
	defer os.remove_all(staging)
	if _, e := git("clone", "--quiet", "--no-checkout", "--shared", "--", repo, staging); e != "" { return {}, e }
	if _, e := git("-C", staging, "checkout", "--quiet", "--detach", commit); e != "" { return {}, e }
	if os.remove_all(fmt.aprintf("%s/.git", staging)) != nil { return {}, "cannot strip repository metadata" }
	sum, ok := hash_tree(staging)
	if !ok { return {}, "cannot hash the exported sources" }
	final := fmt.aprintf("%s/%s", store, sum)
	if !os.exists(final) && os.rename(staging, final) != nil && !os.exists(final) {
		return {}, fmt.aprintf("cannot create `%s`", final)
	}
	if !remember_origin(url, commit, sum) { return {}, fmt.aprintf("cannot write to `%s`", root) }
	return Locked{git = url, rev = rev, commit = commit, sha256 = sum}, ""
}

// A tree in the store is only as good as the claim about where it came from, so what each fetched
// commit contained is written down: a lockfile cannot pair a commit with somebody else's sources.
@(private)
origin_path :: proc(url, commit: string) -> string {
	return fmt.aprintf("%s/origin/%s", cache_root(), sha256_text(fmt.aprintf("%s\n%s", url, commit)))
}

@(private)
remember_origin :: proc(url, commit, sum: string) -> bool {
	dir := fmt.aprintf("%s/origin", cache_root())
	if err := os.make_directory_all(dir); err != nil && err != .Exist { return false }
	return os.write_entire_file(origin_path(url, commit), sum) == nil
}

@(private)
known_origin :: proc(e: Locked) -> bool {
	data, err := os.read_entire_file(origin_path(e.git, e.commit), context.allocator)
	return err == nil && string(data) == e.sha256
}

// The store directory for a locked package, fetched again if missing and always verified.
materialize :: proc(e: Locked) -> (dir: string, err: string) {
	dir = fmt.aprintf("%s/pkg/%s", cache_root(), e.sha256)
	if !os.exists(dir) || !known_origin(e) {
		got, fetch_err := fetch_git(e.git, e.commit, false)
		if fetch_err != "" { return "", fetch_err }
		if got.sha256 != e.sha256 {
			return "", fmt.aprintf("checksum mismatch for `%s` at %s: odin.lock has %s, the repository has %s", e.git, e.commit, e.sha256, got.sha256)
		}
	}
	if sum, ok := hash_tree(dir); !ok || sum != e.sha256 {
		return "", fmt.aprintf("cached sources in `%s` were modified; delete that directory to fetch them again", dir)
	}
	return
}
