// What `std:fs` needs of the operating system, with one meaning on all of them. Every function
// that can fail returns one of the codes of `Error` in fs.odin. All text is UTF-8, on Windows too.
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#else
#define _XOPEN_SOURCE 700
#define _DEFAULT_SOURCE
#endif
#if defined(_WIN32) && !defined(_WIN32_WINNT)
#define _WIN32_WINNT 0x0601
#endif
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <wchar.h>
#else
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#endif

enum { NONE, NOT_FOUND, PERMISSION_DENIED, EXISTS, IS_A_DIRECTORY, NOT_A_DIRECTORY, NOT_EMPTY, INVALID_PATH, OTHER };
// The order of `Kind` in fs.odin.
enum { NOTHING, REGULAR, DIRECTORY, LINK, UNUSUAL };

static int code_of(int e) {
	switch (e) {
	case 0:       return NONE;
	case ENOENT:  return NOT_FOUND;
	case EPERM:
	case EACCES:  return PERMISSION_DENIED;
	case EISDIR:  return IS_A_DIRECTORY;
	case ENOTDIR: return NOT_A_DIRECTORY;
	}
	if (e == EEXIST) return EXISTS;
	if (e == ENOTEMPTY) return NOT_EMPTY;
	return OTHER;
}

// Whatever a function here returns as `char *`, `fs_release` frees.
void fs_release(char *text) { free(text); }

#if defined(_WIN32)
// NULL if `s` is not UTF-8, or if there is no memory.
static wchar_t *wide(const char *s) {
	int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0);
	wchar_t *w = n > 0 ? malloc((size_t)n * sizeof *w) : NULL;
	if (w != NULL) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, w, n);
	return w;
}
// With `/` for every `\`.
static char *narrow_path(const wchar_t *w) {
	int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
	char *s = n > 0 ? malloc((size_t)n) : NULL;
	if (s != NULL) WideCharToMultiByte(CP_UTF8, 0, w, -1, s, n, NULL, NULL);
	for (char *p = s; p != NULL && *p; p++) if (*p == '\\') *p = '/';
	return s;
}
static wchar_t *beside(const wchar_t *directory, const wchar_t *name) { // `directory`\`name`
	size_t n = wcslen(directory), m = wcslen(name);
	wchar_t *path = malloc((n + m + 2) * sizeof *path);
	if (path == NULL) return NULL;
	memcpy(path, directory, n * sizeof *path);
	path[n] = L'\\';
	memcpy(path + n + 1, name, (m + 1) * sizeof *path);
	return path;
}

static int code_of_last(void) {
	switch (GetLastError()) {
	case ERROR_FILE_NOT_FOUND:
	case ERROR_PATH_NOT_FOUND:
	case ERROR_INVALID_DRIVE:
	case ERROR_BAD_NETPATH:
	case ERROR_BAD_NET_NAME:      return NOT_FOUND;
	case ERROR_ACCESS_DENIED:
	case ERROR_WRITE_PROTECT:
	case ERROR_SHARING_VIOLATION: return PERMISSION_DENIED;
	case ERROR_FILE_EXISTS:
	case ERROR_ALREADY_EXISTS:    return EXISTS;
	case ERROR_DIRECTORY:         return NOT_A_DIRECTORY;
	case ERROR_DIR_NOT_EMPTY:     return NOT_EMPTY;
	case ERROR_INVALID_NAME:      return INVALID_PATH;
	}
	return OTHER;
}

// Opens whatever is there, to look at it, not at its content. `follow`: what a link leads to.
static HANDLE look_at(const wchar_t *path, DWORD access, int follow) {
	return CreateFileW(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING,
		FILE_FLAG_BACKUP_SEMANTICS | (follow ? 0 : FILE_FLAG_OPEN_REPARSE_POINT), NULL);
}
static int wide_kind(const wchar_t *path, int follow) {
	DWORD a = GetFileAttributesW(path);
	if (a == INVALID_FILE_ATTRIBUTES) return NOTHING;
	if (a & FILE_ATTRIBUTE_REPARSE_POINT) {
		// Not all of these are links: some stand for files that are stored in another way.
		HANDLE h = look_at(path, FILE_READ_ATTRIBUTES, follow);
		if (h == INVALID_HANDLE_VALUE) return follow ? NOTHING : LINK;
		FILE_ATTRIBUTE_TAG_INFO tag;
		BY_HANDLE_FILE_INFORMATION info;
		int link = !follow && (!GetFileInformationByHandleEx(h, FileAttributeTagInfo, &tag, sizeof tag) ||
			tag.ReparseTag == IO_REPARSE_TAG_SYMLINK || tag.ReparseTag == IO_REPARSE_TAG_MOUNT_POINT);
		if (follow && GetFileInformationByHandle(h, &info)) a = info.dwFileAttributes;
		CloseHandle(h);
		if (link) return LINK;
	}
	return a & FILE_ATTRIBUTE_DIRECTORY ? DIRECTORY : REGULAR;
}
#endif

int fs_kind(const char *path, int follow) {
#if defined(_WIN32)
	wchar_t *w = wide(path);
	int kind = w != NULL ? wide_kind(w, follow) : NOTHING;
	free(w);
	return kind;
#else
	struct stat s;
	if ((follow ? stat(path, &s) : lstat(path, &s)) != 0) return NOTHING;
	return S_ISREG(s.st_mode) ? REGULAR : S_ISDIR(s.st_mode) ? DIRECTORY : S_ISLNK(s.st_mode) ? LINK : UNUSUAL;
#endif
}

// Not for programs that another thread starts meanwhile. If `writing` is 2, the file must not be there yet, and is for this user only.
void *fs_open(const char *path, int writing, int *error) {
#if defined(_WIN32)
	wchar_t *w = wide(path);
	if (w == NULL) { *error = INVALID_PATH; return NULL; }
	errno = 0;
	FILE *f = _wfopen(w, writing == 2 ? L"wbxN" : writing ? L"wbN" : L"rbN");
	*error = f != NULL ? NONE : errno == EACCES && wide_kind(w, 1) == DIRECTORY ? IS_A_DIRECTORY : errno != 0 ? code_of(errno) : OTHER;
	free(w);
#else
	errno = 0;
	FILE *f;
	if (writing == 2) {
		int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
		f = fd < 0 ? NULL : fdopen(fd, "wb");
	} else f = fopen(path, writing ? "wbe" : "rbe");
	*error = f != NULL ? NONE : errno != 0 ? code_of(errno) : OTHER;
#endif
	return f;
}
// How many bytes were read; fewer than asked for at the end, or after an error.
int64_t fs_read(void *file, uint8_t *to, int64_t size, int *error) {
	errno = 0;
	size_t n = fread(to, 1, (size_t)size, file);
	*error = !ferror((FILE *)file) ? NONE : errno != 0 ? code_of(errno) : OTHER;
	return (int64_t)n;
}
int fs_write(void *file, const uint8_t *from, int64_t size) {
	errno = 0;
	if (fwrite(from, 1, (size_t)size, file) == (size_t)size) return NONE;
	return errno != 0 ? code_of(errno) : OTHER;
}
int fs_close(void *file) {
	errno = 0;
	return fclose(file) == 0 ? NONE : errno != 0 ? code_of(errno) : OTHER;
}

int fs_make_directory(const char *path) {
#if defined(_WIN32)
	wchar_t *w = wide(path);
	if (w == NULL) return INVALID_PATH;
	int code = CreateDirectoryW(w, NULL) ? NONE : code_of_last();
	free(w);
	return code;
#else
	return mkdir(path, 0777) == 0 ? NONE : code_of(errno);
#endif
}
int fs_remove(const char *path) {
#if defined(_WIN32)
	wchar_t *w = wide(path);
	if (w == NULL) return INVALID_PATH;
	DWORD a = GetFileAttributesW(w); // of a link itself: those to directories are removed like one
	int code = (a != INVALID_FILE_ATTRIBUTES && a & FILE_ATTRIBUTE_DIRECTORY ? RemoveDirectoryW(w) : DeleteFileW(w)) ? NONE : code_of_last();
	free(w);
	return code;
#else
	if (fs_kind(path, 0) == DIRECTORY) return rmdir(path) == 0 ? NONE : code_of(errno);
	return unlink(path) == 0 ? NONE : code_of(errno);
#endif
}

// Removes what is there and everything inside of it. No link is followed, not even one that takes the
// place of a directory while this is at work. What is gone already is fine.
#if defined(_WIN32)
static int remove_tree(const wchar_t *path) {
	DWORD a = GetFileAttributesW(path);
	if (a == INVALID_FILE_ATTRIBUTES) { int code = code_of_last(); return code == NOT_FOUND ? NONE : code; }
	int directory = (a & FILE_ATTRIBUTE_DIRECTORY) != 0, code = NONE;
	if (directory && !(a & FILE_ATTRIBUTE_REPARSE_POINT)) {
		// As long as this is open without FILE_SHARE_DELETE, nothing else can take its place.
		HANDLE held = CreateFileW(path, FILE_LIST_DIRECTORY, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
		if (held == INVALID_HANDLE_VALUE) { code = code_of_last(); return code == NOT_FOUND ? NONE : code; }
		BY_HANDLE_FILE_INFORMATION info;
		wchar_t *pattern = beside(path, L"*");
		WIN32_FIND_DATAW *data = malloc(sizeof *data); // too large for the stack of a deep tree
		if (pattern == NULL || data == NULL || !GetFileInformationByHandle(held, &info)) code = OTHER;
		else if (!(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
			HANDLE find = FindFirstFileW(pattern, data);
			if (find == INVALID_HANDLE_VALUE) code = GetLastError() == ERROR_FILE_NOT_FOUND ? NONE : code_of_last();
			else {
				do {
					if (wcscmp(data->cFileName, L".") == 0 || wcscmp(data->cFileName, L"..") == 0) continue;
					wchar_t *inner = beside(path, data->cFileName);
					code = inner != NULL ? remove_tree(inner) : OTHER;
					free(inner);
				} while (code == NONE && FindNextFileW(find, data));
				if (code == NONE && GetLastError() != ERROR_NO_MORE_FILES) code = code_of_last();
				FindClose(find);
			}
		}
		free(data);
		free(pattern);
		CloseHandle(held);
		if (code != NONE) return code;
	}
	// Elsewhere, whether a file can be removed is up to its directory, not to the file.
	if (a & FILE_ATTRIBUTE_READONLY) SetFileAttributesW(path, a & ~(DWORD)FILE_ATTRIBUTE_READONLY);
	if (directory ? RemoveDirectoryW(path) : DeleteFileW(path)) return NONE;
	code = code_of_last();
	return code == NOT_FOUND ? NONE : code;
}
#else
static int remove_at(int parent, const char *name) {
	struct stat s;
	if (fstatat(parent, name, &s, AT_SYMLINK_NOFOLLOW) != 0) return errno == ENOENT ? NONE : code_of(errno);
	if (!S_ISDIR(s.st_mode)) return unlinkat(parent, name, 0) == 0 || errno == ENOENT ? NONE : code_of(errno);
	if (unlinkat(parent, name, AT_REMOVEDIR) == 0 || errno == ENOENT) return NONE;
	if (errno != ENOTEMPTY && errno != EEXIST) return code_of(errno);
	int here = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	if (here < 0) return errno == ENOENT ? NONE : code_of(errno);
	DIR *dir = fdopendir(here);
	if (dir == NULL) { int code = code_of(errno); close(here); return code; }
	// Removing entries can make a listing skip some, so it is read until there are none.
	int code = NONE, any = 1;
	while (code == NONE && any) {
		any = 0;
		rewinddir(dir);
		for (;;) {
			errno = 0;
			struct dirent *e = readdir(dir);
			if (e == NULL) { code = code_of(errno); break; }
			if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
			any = 1;
			if ((code = remove_at(here, e->d_name)) != NONE) break;
		}
	}
	closedir(dir);
	if (code != NONE) return code;
	return unlinkat(parent, name, AT_REMOVEDIR) == 0 || errno == ENOENT ? NONE : code_of(errno);
}
#endif
static int is_slash(char c) {
#if defined(_WIN32)
	return c == '/' || c == '\\';
#else
	return c == '/';
#endif
}
// `path` without the slashes at its end, behind which a link would be followed. NULL if it ends in no
// name: it is a root, or `.` or `..`, which nobody means to remove.
static char *without_slashes(const char *path) {
	size_t end = strlen(path), dots = 0;
	while (end > 0 && is_slash(path[end-1])) end--;
	if (end == 0) return NULL;
	size_t from = end;
#if defined(_WIN32)
	// Dots and spaces at the end of a name do not count, however many there are.
	while (from > 0 && !is_slash(path[from-1]) && path[from-1] != ':') { from--; dots += path[from] == '.' || path[from] == ' '; }
	if (dots == end - from) return NULL;
#else
	while (from > 0 && !is_slash(path[from-1])) { from--; dots += path[from] == '.'; }
	if (dots == end - from && dots <= 2) return NULL;
#endif
	char *cut = malloc(end + 1);
	if (cut != NULL) { memcpy(cut, path, end); cut[end] = 0; }
	return cut;
}
int fs_remove_all(const char *path) {
	char *cut = without_slashes(path);
	if (cut == NULL) return INVALID_PATH;
#if defined(_WIN32)
	wchar_t *w = wide(cut);
	int code = w != NULL ? remove_tree(w) : INVALID_PATH;
	free(w);
#else
	int code = remove_at(AT_FDCWD, cut);
#endif
	free(cut);
	return code;
}

int fs_rename(const char *from, const char *to) {
#if defined(_WIN32)
	wchar_t *a = wide(from), *b = wide(to);
	int code = a == NULL || b == NULL ? INVALID_PATH : MoveFileExW(a, b, MOVEFILE_REPLACE_EXISTING) ? NONE : code_of_last();
	free(a);
	free(b);
	return code;
#else
	return rename(from, to) == 0 ? NONE : code_of(errno);
#endif
}

// Gives `to` the owner, the group and the permissions of the file `from`, as far as this user may. If that is anything else, or not there, `to` keeps its own.
void fs_copy_mode(const char *from, const char *to) {
#if defined(_WIN32)
	(void)from; (void)to; // inherited from the directory
#else
	struct stat s;
	if (lstat(from, &s) != 0 || !S_ISREG(s.st_mode)) return;
	mode_t mode = s.st_mode & 0777;
	// Only root can give a file away. Its owner can choose the group, if they are in it; if not, the group that the
	// file has now may do no more than everybody.
	if (chown(to, s.st_uid, s.st_gid) != 0 && chown(to, (uid_t)-1, s.st_gid) != 0) mode &= ~(mode_t)070 | (mode & 07) << 3;
	(void)!chmod(to, mode);
#endif
}

// What a link says, as it is written there. NULL if that cannot be told; OTHER if it is no link.
char *fs_read_link(const char *path, int *error) {
	char *target = NULL;
	*error = OTHER;
#if defined(_WIN32)
	wchar_t *w = wide(path);
	if (w == NULL) { *error = INVALID_PATH; return NULL; }
	HANDLE h = look_at(w, 0, 0);
	free(w);
	if (h == INVALID_HANDLE_VALUE) { *error = code_of_last(); return NULL; }
	// The tag; how much follows; where in the text the real name and the one to show begin and how long
	// they are; a flag, for symbolic links only; the text. windows.h does not declare it.
	uint8_t *data = malloc(MAXIMUM_REPARSE_DATA_BUFFER_SIZE);
	DWORD size = 0, tag = 0;
	if (data != NULL && DeviceIoControl(h, FSCTL_GET_REPARSE_POINT, NULL, 0, data, MAXIMUM_REPARSE_DATA_BUFFER_SIZE, &size, NULL) && size >= 16) {
		USHORT place[4];
		memcpy(&tag, data, sizeof tag);
		memcpy(place, data + 8, sizeof place);
		size_t text = tag == IO_REPARSE_TAG_SYMLINK ? 20 : 16;
		int shown = place[3] > 0;
		size_t at = text + place[shown ? 2 : 0], n = place[shown ? 3 : 1];
		wchar_t *name = (tag == IO_REPARSE_TAG_SYMLINK || tag == IO_REPARSE_TAG_MOUNT_POINT) && at + n <= size ? malloc(n + sizeof *name) : NULL;
		if (name != NULL) {
			memcpy(name, data + at, n);
			name[n / sizeof *name] = 0;
			target = narrow_path(!shown && wcsncmp(name, L"\\??\\", 4) == 0 ? name + 4 : name);
			free(name);
		}
	}
	free(data);
	CloseHandle(h);
#else
	for (size_t size = 256; size < (size_t)1 << 24; size *= 2) {
		target = malloc(size);
		if (target == NULL) return NULL;
		ssize_t n = readlink(path, target, size);
		if (n >= 0 && (size_t)n < size) { target[n] = 0; break; }
		if (n < 0) *error = code_of(errno);
		free(target);
		target = NULL;
		if (n < 0) return NULL;
	}
#endif
	if (target != NULL) *error = NONE;
	return target;
}

// The names in a directory, one after the other.
typedef struct {
#if defined(_WIN32)
	HANDLE find;
	WIN32_FIND_DATAW data;
	int fresh;
	char *name;
#else
	DIR *dir;
#endif
} Listing;

void *fs_list(const char *path, int *error) {
	Listing *l = calloc(1, sizeof *l);
	if (l == NULL) { *error = OTHER; return NULL; }
#if defined(_WIN32)
	wchar_t *w = wide(path), *pattern = w != NULL ? beside(w, L"*") : NULL;
	l->find = pattern != NULL ? FindFirstFileW(pattern, &l->data) : INVALID_HANDLE_VALUE;
	l->fresh = 1;
	int failed = l->find == INVALID_HANDLE_VALUE, kind = failed && w != NULL ? wide_kind(w, 1) : NOTHING;
	*error = !failed ? NONE : w == NULL ? INVALID_PATH : kind == NOTHING ? NOT_FOUND : kind == REGULAR ? NOT_A_DIRECTORY : pattern == NULL ? OTHER : code_of_last();
	free(pattern);
	free(w);
#else
	l->dir = opendir(path);
	int failed = l->dir == NULL;
	*error = failed ? code_of(errno) : NONE;
#endif
	if (failed) { free(l); return NULL; }
	return l;
}
// NULL at the end, or after an error. The name is good until the next call.
const char *fs_list_next(void *listing, int *error) {
	Listing *l = listing;
	*error = NONE;
	for (;;) {
#if defined(_WIN32)
		if (!l->fresh && !FindNextFileW(l->find, &l->data)) {
			if (GetLastError() != ERROR_NO_MORE_FILES) *error = OTHER;
			return NULL;
		}
		l->fresh = 0;
		free(l->name);
		const char *name = l->name = narrow_path(l->data.cFileName);
		if (name == NULL) { *error = OTHER; return NULL; }
#else
		errno = 0;
		struct dirent *e = readdir(l->dir);
		if (e == NULL) { *error = code_of(errno); return NULL; }
		const char *name = e->d_name;
#endif
		if (strcmp(name, ".") != 0 && strcmp(name, "..") != 0) return name;
	}
}
void fs_list_end(void *listing) {
	Listing *l = listing;
#if defined(_WIN32)
	FindClose(l->find);
	free(l->name);
#else
	closedir(l->dir);
#endif
	free(l);
}

// The path without links, `.` and `..`, or NULL.
char *fs_absolute(const char *path, int *error) {
#if defined(_WIN32)
	wchar_t *w = wide(path);
	if (w == NULL) { *error = INVALID_PATH; return NULL; }
	HANDLE h = look_at(w, 0, 1);
	free(w);
	if (h == INVALID_HANDLE_VALUE) { *error = code_of_last(); return NULL; }
	char *full = NULL;
	DWORD room = GetFinalPathNameByHandleW(h, NULL, 0, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
	wchar_t *name = room > 0 ? malloc(((size_t)room + 1) * sizeof *name) : NULL;
	DWORD n = name != NULL ? GetFinalPathNameByHandleW(h, name, room + 1, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS) : 0;
	if (n > 0 && n <= room) {
		// \\?\C:\a is C:\a, and \\?\UNC\server\a is \\server\a.
		wchar_t *start = name;
		if (wcsncmp(name, L"\\\\?\\UNC\\", 8) == 0) { start = name + 6; *start = L'\\'; }
		else if (wcsncmp(name, L"\\\\?\\", 4) == 0) start = name + 4;
		full = narrow_path(start);
	}
	free(name);
	CloseHandle(h);
	*error = full != NULL ? NONE : OTHER;
#else
	char *full = realpath(path, NULL);
	*error = full != NULL ? NONE : code_of(errno);
#endif
	return full;
}
