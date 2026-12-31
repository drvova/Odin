package pkgman

import "std:fmt"
import "std:fs"
import "std:hash"
import "std:os"
import "std:strings"

// `~/.odin/cache` layout:
//   git/<sha256 of url>.git   bare clones
//   pkg/<sha256 of tree>/     immutable, content-addressed package sources
//   origin/<sha256>           for a url and commit, or for the checksum, name and version of an archive: the tree it was found to contain
//   registry/                 what was read from registries, see registry.odin
//   build/<key>.*             compiler outputs, owned by the `cache` package
cache_root :: proc() -> String {
	dir, given := os.get_env("ODIN_CACHE_DIR")
	if given && dir != "" { return dir }
	home, known := os.get_env(HOME)
	if !known || home == "" { home = String(".") }
	return strings.concatenate({home, "/.odin/cache"})
}

@(private)
HOME :: "USERPROFILE" when ODIN_OS == .Windows else "HOME"

// Hash of a source tree: sorted relative paths, entry kinds, sizes and contents.
hash_tree :: proc(dir: string) -> (sum: String, ok: bool) {
	h := hash.sha256_start()
	if !hash_directory(inout h, dir, "") { return String{}, false }
	return hash.sha256_hex(h), true
}

@(private)
hash_directory :: proc(inout h: hash.Sha256, dir, rel: string) -> bool {
	entries, err := fs.read_directory(dir) // sorted by name
	if err != .None { return false }
	for entry in entries {
		full := strings.concatenate({dir, "/", entry.name})
		name := strings.concatenate({rel, entry.name})
		#partial switch entry.kind {
		case .Directory:
			hash.sha256_text(inout h, fmt.aprintf("dir %s\x00", name))
			if !hash_directory(inout h, full, strings.concatenate({name, "/"})) { return false }
		case .Symlink:
			target, unread := fs.read_link(full)
			if unread != .None { return false }
			hash.sha256_text(inout h, fmt.aprintf("link %s\x00%s\x00", name, target))
		case:
			data, unread := fs.read_entire_file(full)
			if unread != .None { return false }
			hash.sha256_text(inout h, fmt.aprintf("file %s\x00%d\x00", name, len(data)))
			hash.sha256_bytes(inout h, data[:])
		}
	}
	return true
}

// What git wrote to standard output, or what it complained about.
@(private)
git :: proc(args: []string) -> (out: String, err: String) {
	// Run from a git hook, the compiler inherits variables that point git at the user's repository.
	// Programs are run with the environment of this process, so they have to go from there.
	for name in ([]string{"GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX", "GIT_COMMON_DIR", "GIT_NAMESPACE", "GIT_OBJECT_DIRECTORY",
		"GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_SHALLOW_FILE", "GIT_GRAFT_FILE", "GIT_REPLACE_REF_BASE", "GIT_IMPLICIT_WORK_TREE"}) {
		os.unset_env(name)
	}
	command: [dynamic]string
	append(inout command, "git", "-c", "core.autocrlf=false", "-c", "advice.detachedHead=false")
	for a in args { append(inout command, a) }
	result, failed := os.run_split(command[:])
	if failed != .None { return String{}, String("could not run `git`; is it installed?") }
	if result.code != 0 {
		text := strings.trim_space(result.errors)
		return String{}, String(text if text != "" else "git failed")
	}
	return String(strings.trim_space(result.out)), String{}
}

// `scheme://...`, an absolute path, or ssh's `host:path`.
@(private)
is_absolute_url :: proc(url: string) -> bool {
	if strings.contains(url, "://") || strings.has_prefix(url, "/") || strings.has_prefix(url, "\\") { return true }
	colon := strings.index_byte(url, ':')
	return colon > 0 && strings.index_any(url[:colon], "/\\") < 0
}

// The commit `rev` stands for, "" if there is none.
@(private)
resolve :: proc(repo, rev: string) -> String {
	commit, err := git({"--git-dir", repo, "rev-parse", "--verify", "--quiet", "--end-of-options", strings.concatenate({rev if rev != "" else "HEAD", "^{commit}"})})
	return commit if err == "" else String{}
}

// The clone remembers which branch was the default one when it was made. It may be another one by now.
@(private)
follow_head :: proc(repo: string) {
	said, err := git({"--git-dir", repo, "ls-remote", "--symref", "origin", "HEAD"})
	if err != "" { return }
	REF :: "ref: "
	for line in strings.split_lines(said) {
		tab := strings.index_byte(line, '\t')
		if tab > len(REF) && strings.has_prefix(line, "ref: refs/heads/") { git({"--git-dir", repo, "symbolic-ref", "HEAD", line[len(REF):tab]}) }
	}
}

// Clones or refreshes `url`, resolves `rev` and exports that commit into the content store.
fetch_git :: proc(url, rev: string, refresh: bool) -> (locked: Locked, err: String) {
	if strings.has_prefix(url, "-") || strings.has_prefix(rev, "-") {
		return {}, String("a git url or revision may not start with `-`")
	}
	if !is_absolute_url(url) {
		return {}, String("a git url has to be absolute: a relative one means something else in every directory")
	}
	root := cache_root()
	repo := fmt.aprintf("%s/git/%s.git", root, hash.sha256(url))
	fresh := false
	if !fs.exists(repo) {
		if fs.make_directory_all(fmt.aprintf("%s/git", root)) != .None {
			return {}, fmt.aprintf("cannot create `%s/git`", root)
		}
		staging := fmt.aprintf("%s.tmp%d", repo, os.get_pid())
		_, e := git({"clone", "--quiet", "--bare", "--", url, staging})
		if e != "" {
			fs.remove_all(staging)
			return {}, e
		}
		if fs.rename(staging, repo) != .None && !fs.exists(repo) {
			return {}, fmt.aprintf("cannot create `%s`", repo)
		}
		fresh = true
	}
	commit := resolve(repo, rev)
	if !fresh && (refresh || commit == "") {
		_, e := git({"--git-dir", repo, "fetch", "--quiet", "--tags", "--force", "--prune", "origin", "+refs/heads/*:refs/heads/*"})
		if e != "" { return {}, e }
		if rev == "" { follow_head(repo) }
		commit = resolve(repo, rev)
	}
	if !is_hex(commit) { return {}, fmt.aprintf("revision `%s` not found in `%s`", rev if rev != "" else "HEAD", url) }

	store := fmt.aprintf("%s/pkg", root)
	if fs.make_directory_all(store) != .None { return {}, fmt.aprintf("cannot create `%s`", store) }
	staging := fmt.aprintf("%s/tmp-%s-%d", store, commit, os.get_pid())
	fs.remove_all(staging)
	defer fs.remove_all(staging)
	_, not_cloned := git({"clone", "--quiet", "--no-checkout", "--shared", "--", repo, staging})
	if not_cloned != "" { return {}, not_cloned }
	_, not_checked_out := git({"-C", staging, "checkout", "--quiet", "--detach", commit})
	if not_checked_out != "" { return {}, not_checked_out }
	if fs.remove_all(fmt.aprintf("%s/.git", staging)) != .None { return {}, String("cannot strip repository metadata") }
	sum, ok := hash_tree(staging)
	if !ok { return {}, String("cannot hash the exported sources") }
	final := fmt.aprintf("%s/%s", store, sum)
	if !fs.exists(final) && fs.rename(staging, final) != .None && !fs.exists(final) {
		return {}, fmt.aprintf("cannot create `%s`", final)
	}
	if !remember_origin(url, commit, sum) { return {}, fmt.aprintf("cannot write to `%s`", root) }
	return Locked{git = keep(url), rev = keep(rev), commit = strings.leak(sink commit), sha256 = strings.leak(sink sum)}, String{}
}

// A tree in the store is only as good as the claim about where it came from, so what each fetched
// commit contained is written down: a lockfile cannot pair a commit with somebody else's sources.
@(private)
origin_path :: proc(url, commit: string) -> String {
	return fmt.aprintf("%s/origin/%s", cache_root(), hash.sha256(fmt.aprintf("%s\n%s", url, commit)))
}

@(private)
remember_origin :: proc(url, commit, sum: string) -> bool {
	if fs.make_directory_all(fmt.aprintf("%s/origin", cache_root())) != .None { return false }
	return fs.write_text(origin_path(url, commit), sum) == .None
}

@(private)
known_origin :: proc(e: Locked) -> bool {
	sum, err := fs.read_text(origin_path(e.git, e.commit) if e.git != "" else origin_path(ARCHIVE, archive_key(e)))
	return err == .None && sum == e.sha256
}

// Finds out what fits, and fetches it. `refresh`: also look for something newer where the clone has an answer.
fetch :: proc(want: Locked, refresh: bool) -> (locked: Locked, err: String) {
	if want.git != "" { return fetch_git(want.git, want.rev, refresh) }
	return fetch_registry(want)
}

// Where a locked package is, if it is there.
store_of :: proc(e: Locked) -> String { return fmt.aprintf("%s/pkg/%s", cache_root(), e.sha256) }

// The store directory for a locked package, fetched again if missing and always verified.
materialize :: proc(e: Locked) -> (dir: String, err: String) {
	store := store_of(e)
	if e.git == "" {
		if !fs.exists(store) || !known_origin(e) {
			got, failed := unpack(e)
			if failed != "" { return String{}, failed }
			if got != e.sha256 { return String{}, fmt.aprintf("checksum mismatch for `%s` %s: odin.lock has %s for its files, the archive contains %s", e.name, e.version, e.sha256, got) }
		}
	} else if !fs.exists(store) || !known_origin(e) {
		got, failed := fetch_git(e.git, e.commit, false)
		if failed != "" { return String{}, failed }
		if got.sha256 != e.sha256 {
			return String{}, fmt.aprintf("checksum mismatch for `%s` at %s: odin.lock has %s, the repository has %s", e.git, e.commit, e.sha256, got.sha256)
		}
	}
	sum, ok := hash_tree(store)
	if !ok || sum != e.sha256 {
		return String{}, fmt.aprintf("cached sources in `%s` were modified; delete that directory to fetch them again", store)
	}
	return store, String{}
}
