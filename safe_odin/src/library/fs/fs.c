// What `std:fs` needs of the operating system, with one meaning on all of them. Every function
// that can fail returns one of the codes of `Error` in fs.odin.
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#else
#define _XOPEN_SOURCE 700
#define _DEFAULT_SOURCE
#endif
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <direct.h>
#include <io.h>
#include <windows.h>
#else
#include <dirent.h>
#include <unistd.h>
#endif

enum { NONE, NOT_FOUND, PERMISSION_DENIED, EXISTS, IS_A_DIRECTORY, NOT_A_DIRECTORY, NOT_EMPTY, INVALID_PATH, OTHER };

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

// 0 if there is nothing (that can be looked at), 1 for a file, 2 a directory, 3 a symbolic link, 4 anything else.
int fs_kind(const char *path, int follow) {
#if defined(_WIN32)
	DWORD a = GetFileAttributesA(path);
	if (a == INVALID_FILE_ATTRIBUTES) return 0;
	if (!follow && (a & FILE_ATTRIBUTE_REPARSE_POINT)) return 3;
	return a & FILE_ATTRIBUTE_DIRECTORY ? 2 : 1;
#else
	struct stat s;
	if ((follow ? stat(path, &s) : lstat(path, &s)) != 0) return 0;
	return S_ISREG(s.st_mode) ? 1 : S_ISDIR(s.st_mode) ? 2 : S_ISLNK(s.st_mode) ? 3 : 4;
#endif
}

// Not for programs that another thread starts meanwhile.
#if defined(_WIN32)
#define READ "rbN"
#define WRITE "wbN"
#else
#define READ "rbe"
#define WRITE "wbe"
#endif
void *fs_open(const char *path, int writing, int *error) {
	errno = 0;
	FILE *f = fopen(path, writing ? WRITE : READ);
	*error = f != NULL ? NONE : errno != 0 ? code_of(errno) : OTHER;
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
	return _mkdir(path) == 0 ? NONE : code_of(errno);
#else
	return mkdir(path, 0777) == 0 ? NONE : code_of(errno);
#endif
}
int fs_remove(const char *path) {
#if defined(_WIN32)
	if (fs_kind(path, 1) == 2) return _rmdir(path) == 0 ? NONE : code_of(errno);
	return _unlink(path) == 0 ? NONE : code_of(errno);
#else
	if (fs_kind(path, 0) == 2) return rmdir(path) == 0 ? NONE : code_of(errno);
	return unlink(path) == 0 ? NONE : code_of(errno);
#endif
}
int fs_rename(const char *from, const char *to) {
#if defined(_WIN32)
	if (MoveFileExA(from, to, MOVEFILE_REPLACE_EXISTING)) return NONE;
	DWORD e = GetLastError();
	return e == ERROR_FILE_NOT_FOUND || e == ERROR_PATH_NOT_FOUND ? NOT_FOUND : e == ERROR_ACCESS_DENIED ? PERMISSION_DENIED : OTHER;
#else
	return rename(from, to) == 0 ? NONE : code_of(errno);
#endif
}

// The names in a directory, one after the other.
typedef struct {
#if defined(_WIN32)
	HANDLE find;
	WIN32_FIND_DATAA data;
	int fresh;
#else
	DIR *dir;
#endif
} Listing;

void *fs_list(const char *path, int *error) {
	Listing *l = calloc(1, sizeof *l);
	if (l == NULL) { *error = OTHER; return NULL; }
#if defined(_WIN32)
	size_t n = strlen(path);
	char *pattern = malloc(n + 3);
	if (pattern != NULL) { memcpy(pattern, path, n); memcpy(pattern + n, "/*", 3); }
	l->find = pattern != NULL ? FindFirstFileA(pattern, &l->data) : INVALID_HANDLE_VALUE;
	free(pattern);
	l->fresh = 1;
	int failed = l->find == INVALID_HANDLE_VALUE;
	*error = !failed ? NONE : fs_kind(path, 1) == 0 ? NOT_FOUND : fs_kind(path, 1) == 1 ? NOT_A_DIRECTORY : OTHER;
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
		if (!l->fresh && !FindNextFileA(l->find, &l->data)) {
			if (GetLastError() != ERROR_NO_MORE_FILES) *error = OTHER;
			return NULL;
		}
		l->fresh = 0;
		const char *name = l->data.cFileName;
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
#else
	closedir(l->dir);
#endif
	free(l);
}

// The path without links, `.` and `..`, or NULL. `fs_release` frees it.
char *fs_absolute(const char *path, int *error) {
	errno = 0;
#if defined(_WIN32)
	char *full = fs_kind(path, 1) != 0 ? _fullpath(NULL, path, 0) : NULL;
	*error = full != NULL ? NONE : NOT_FOUND;
#else
	char *full = realpath(path, NULL);
	*error = full != NULL ? NONE : code_of(errno);
#endif
	return full;
}
void fs_release(char *path) { free(path); }
