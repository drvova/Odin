// What `std:os` needs of the operating system.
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
#if defined(_WIN32)
#include <direct.h>
#include <process.h>
#else
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
#endif

const char *os_get_env(const char *name) { return getenv(name); }

int64_t os_get_pid(void) {
#if defined(_WIN32)
	return _getpid();
#else
	return getpid();
#endif
}

// `os_release` frees it. NULL if there is none.
char *os_working_directory(void) {
#if defined(_WIN32)
	char *path = _getcwd(NULL, 0);
	for (char *p = path; p != NULL && *p; p++) if (*p == '\\') *p = '/';
	return path;
#else
	for (size_t size = 256; size < (size_t)1 << 24; size *= 2) {
		char *path = malloc(size);
		if (path == NULL) return NULL;
		if (getcwd(path, size) != NULL) return path;
		free(path);
		if (errno != ERANGE) return NULL;
	}
	return NULL;
#endif
}
void os_release(char *path) { free(path); }

// The next byte of standard input, or -1.
int os_read_byte(void) { return getchar(); }

enum { NONE, NOT_FOUND, PERMISSION_DENIED, UNSUPPORTED, OTHER };

// Starts a program. `args` holds `count` texts, each ending in a zero byte. If `output` is not NULL,
// it receives a descriptor to read what the program writes to standard output and standard error.
int os_start(const char *args, int count, int64_t *process, int *output) {
	fflush(NULL);
#if defined(_WIN32)
	(void)args; (void)count; (void)process; (void)output;
	return UNSUPPORTED;
#else
	int ends[2] = {-1, -1}, e = 0;
	pid_t pid = 0;
	posix_spawn_file_actions_t actions;
	char **argv = calloc((size_t)count + 1, sizeof *argv);
	if (argv == NULL) return OTHER;
	for (int i = 0; i < count; i++) { argv[i] = (char *)args; args += strlen(args) + 1; }
	if (output != NULL && pipe(ends) != 0) { free(argv); return OTHER; }
	posix_spawn_file_actions_init(&actions);
	if (output != NULL) {
		fcntl(ends[0], F_SETFD, FD_CLOEXEC);
		fcntl(ends[1], F_SETFD, FD_CLOEXEC);
		posix_spawn_file_actions_adddup2(&actions, ends[1], 1);
		posix_spawn_file_actions_adddup2(&actions, ends[1], 2);
	}
	e = posix_spawnp(&pid, argv[0], &actions, NULL, argv, environ);
	posix_spawn_file_actions_destroy(&actions);
	free(argv);
	if (output != NULL) {
		close(ends[1]);
		if (e == 0) *output = ends[0]; else close(ends[0]);
	}
	*process = pid;
	return e == 0 ? NONE : e == ENOENT || e == ENOTDIR ? NOT_FOUND : e == EACCES || e == EPERM ? PERMISSION_DENIED : OTHER;
#endif
}

// How many bytes were read, 0 at the end.
int64_t os_read(int descriptor, uint8_t *to, int64_t size) {
#if defined(_WIN32)
	(void)descriptor; (void)to; (void)size;
	return 0;
#else
	ssize_t n;
	do n = read(descriptor, to, (size_t)size); while (n < 0 && errno == EINTR);
	return n > 0 ? n : 0;
#endif
}

// Waits for the program and returns its exit code; 128 and the signal's number if one ended it.
int os_finish(int64_t process, int output) {
#if defined(_WIN32)
	(void)process; (void)output;
	return -1;
#else
	int status = 0;
	if (output >= 0) close(output);
	while (waitpid((pid_t)process, &status, 0) < 0) if (errno != EINTR) return -1;
	return WIFEXITED(status) ? WEXITSTATUS(status) : WIFSIGNALED(status) ? 128 + WTERMSIG(status) : -1;
#endif
}
