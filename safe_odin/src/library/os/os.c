// What `std:os` needs of the operating system. All text is UTF-8, on Windows too.
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#else
#define _GNU_SOURCE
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
#include <shellapi.h>
#include <fcntl.h>
#include <io.h>
#include <wchar.h>
#else
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif
extern char **environ;
#endif

// In the order of `Error` in os.odin.
enum { NONE, NOT_FOUND, PERMISSION_DENIED, UNSUPPORTED, OTHER, INVALID_ARGUMENT };

// Runs `start` on a stack of `size` bytes, and waits for it. 0 if there is no room for one.
struct on_stack { void (*start)(void); };
#if defined(_WIN32)
static DWORD WINAPI on_stack(LPVOID arg) { ((struct on_stack *)arg)->start(); return 0; }
int32_t os_on_stack(int64_t size, void (*start)(void)) {
	struct on_stack arg = {start};
	HANDLE thread = size > 0 ? CreateThread(NULL, (SIZE_T)size, on_stack, &arg, STACK_SIZE_PARAM_IS_A_RESERVATION, NULL) : NULL;
	if (thread == NULL) return 0;
	WaitForSingleObject(thread, INFINITE);
	CloseHandle(thread);
	return 1;
}
#else
static void *on_stack(void *arg) { ((struct on_stack *)arg)->start(); return NULL; }
int32_t os_on_stack(int64_t size, void (*start)(void)) {
	struct on_stack arg = {start};
	pthread_attr_t with;
	pthread_t thread;
	if (size <= 0 || pthread_attr_init(&with) != 0) return 0;
	size_t page = (size_t)sysconf(_SC_PAGESIZE);
	int failed = pthread_attr_setstacksize(&with, ((size_t)size + page - 1) / page * page);
	if (!failed) failed = pthread_create(&thread, &with, on_stack, &arg);
	pthread_attr_destroy(&with);
	return !failed && pthread_join(thread, NULL) == 0;
}
#endif

// Whatever a function here returns as `char *`, `os_release` frees.
void os_release(char *text) { free(text); }

#if defined(_WIN32)
// NULL if `s` is not UTF-8, or if there is no memory.
static wchar_t *wide(const char *s) {
	int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0);
	wchar_t *w = n > 0 ? malloc((size_t)n * sizeof *w) : NULL;
	if (w != NULL) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, w, n);
	return w;
}
static char *narrow(const wchar_t *w) {
	int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
	char *s = n > 0 ? malloc((size_t)n) : NULL;
	if (s != NULL) WideCharToMultiByte(CP_UTF8, 0, w, -1, s, n, NULL, NULL);
	return s;
}
static char *narrow_path(const wchar_t *w) {
	char *s = narrow(w);
	for (char *p = s; p != NULL && *p; p++) if (*p == '\\') *p = '/';
	return s;
}
#endif

// The command line. Windows hands `main` one that has been through the local code page.
#if defined(_WIN32)
static INIT_ONCE command_line_once = INIT_ONCE_STATIC_INIT;
static char **command_line;
static int command_line_count;
static BOOL CALLBACK read_command_line(PINIT_ONCE once, PVOID parameter, PVOID *context) {
	(void)once; (void)parameter; (void)context;
	int count = 0;
	wchar_t **from = CommandLineToArgvW(GetCommandLineW(), &count);
	char **to = from != NULL && count > 0 ? calloc((size_t)count, sizeof *to) : NULL;
	for (int i = 0; to != NULL && i < count; i++) to[i] = narrow(from[i]);
	if (from != NULL) LocalFree(from);
	command_line = to;
	command_line_count = to != NULL ? count : 0;
	return TRUE;
}
int64_t os_arg_count(void) {
	InitOnceExecuteOnce(&command_line_once, read_command_line, NULL, NULL);
	return command_line_count;
}
const char *os_arg(int64_t i) { return i >= 0 && i < os_arg_count() && command_line[i] != NULL ? command_line[i] : ""; }
#else
// The compiler's own runtime.
extern int64_t odin_arg_count(void);
extern const char *odin_arg(int64_t i);
int64_t os_arg_count(void) { return odin_arg_count(); }
const char *os_arg(int64_t i) { return odin_arg(i); }
#endif

// The environment. Elsewhere than on Windows, looking at it while another thread changes it is on us.
#if !defined(_WIN32)
static pthread_mutex_t environment = PTHREAD_MUTEX_INITIALIZER;
#endif

// NULL if there is no such variable.
char *os_get_env(const char *name) {
#if defined(_WIN32)
	wchar_t *key = wide(name), *value = NULL;
	if (key == NULL) return NULL;
	for (DWORD room = 256;;) {
		wchar_t *more = realloc(value, room * sizeof *more);
		if (more == NULL) break;
		value = more;
		SetLastError(ERROR_SUCCESS);
		DWORD n = GetEnvironmentVariableW(key, value, room);
		if (n == 0 && GetLastError() != ERROR_SUCCESS) break;
		if (n < room) {
			value[n] = 0;
			char *out = narrow(value);
			free(value);
			free(key);
			return out;
		}
		room = n + 1; // another thread may have made it longer since
	}
	free(value);
	free(key);
	return NULL;
#else
	pthread_mutex_lock(&environment);
	const char *value = getenv(name);
	char *out = value != NULL ? strdup(value) : NULL;
	pthread_mutex_unlock(&environment);
	return out;
#endif
}

void os_unset_env(const char *name) {
	if (name[0] == 0 || strchr(name, '=') != NULL) return; // no variable is called that
#if defined(_WIN32)
	wchar_t *key = wide(name);
	if (key != NULL) SetEnvironmentVariableW(key, NULL);
	free(key);
#else
	pthread_mutex_lock(&environment);
	unsetenv(name);
	pthread_mutex_unlock(&environment);
#endif
}

int64_t os_get_pid(void) {
#if defined(_WIN32)
	return GetCurrentProcessId();
#else
	return getpid();
#endif
}

// NULL if there is none.
char *os_working_directory(void) {
#if defined(_WIN32)
	wchar_t *path = NULL;
	for (DWORD room = 256;;) {
		wchar_t *more = realloc(path, room * sizeof *more);
		if (more == NULL) break;
		path = more;
		DWORD n = GetCurrentDirectoryW(room, path);
		if (n == 0) break;
		if (n < room) {
			char *out = narrow_path(path);
			free(path);
			return out;
		}
		room = n + 1;
	}
	free(path);
	return NULL;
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

// The file this program was started from. NULL if that cannot be told, or if it is gone.
char *os_executable_path(void) {
#if defined(_WIN32)
	for (DWORD room = 256; room < 1u << 20; room *= 2) {
		wchar_t *path = malloc(room * sizeof *path);
		if (path == NULL) return NULL;
		DWORD n = GetModuleFileNameW(NULL, path, room);
		char *out = n > 0 && n < room ? narrow_path(path) : NULL;
		free(path);
		if (n < room) return out;
	}
	return NULL;
#elif defined(__APPLE__)
	uint32_t size = 0;
	_NSGetExecutablePath(NULL, &size);
	char *path = malloc((size_t)size + 1);
	if (path == NULL) return NULL;
	char *full = _NSGetExecutablePath(path, &size) == 0 ? realpath(path, NULL) : NULL;
	free(path);
	return full;
#elif defined(__linux__)
	for (size_t size = 256; size < (size_t)1 << 24; size *= 2) {
		char *path = malloc(size);
		if (path == NULL) return NULL;
		ssize_t n = readlink("/proc/self/exe", path, size);
		if (n >= 0 && (size_t)n < size) {
			path[n] = 0;
			if (access(path, F_OK) == 0) return path;
		}
		free(path);
		if (n < 0 || (size_t)n < size) return NULL;
	}
	return NULL;
#else
	return NULL;
#endif
}

int os_is_terminal(int descriptor) {
	if (descriptor < 0 || descriptor > 2) return 0;
#if defined(_WIN32)
	// Not _isatty: it takes NUL for a terminal.
	DWORD mode;
	return GetConsoleMode(GetStdHandle(descriptor == 0 ? STD_INPUT_HANDLE : descriptor == 1 ? STD_OUTPUT_HANDLE : STD_ERROR_HANDLE), &mode) != 0;
#else
	return isatty(descriptor) == 1;
#endif
}

#if defined(_WIN32)
static SRWLOCK input = SRWLOCK_INIT;
#define LOCK_INPUT() AcquireSRWLockExclusive(&input)
#define UNLOCK_INPUT() ReleaseSRWLockExclusive(&input)
#define NEXT_INPUT() getc(stdin)
#else
#define LOCK_INPUT() flockfile(stdin)
#define UNLOCK_INPUT() funlockfile(stdin)
#define NEXT_INPUT() getc_unlocked(stdin)
#endif

// Standard input up to and including the next line break, or all of it. No other thread gets
// a part of the same line. The length is -1 if there is no memory.
char *os_read_input(int line, int64_t *length) {
	char *text = NULL;
	size_t n = 0, room = 0;
	int c;
	LOCK_INPUT();
#if defined(_WIN32)
	_setmode(_fileno(stdin), _O_BINARY); // every byte, and Ctrl-Z is not the end
#endif
	while ((c = NEXT_INPUT()) != EOF) {
		if (n == room) {
			char *more = realloc(text, room = room < 128 ? 128 : room * 2);
			if (more == NULL) { free(text); UNLOCK_INPUT(); *length = -1; return NULL; }
			text = more;
		}
		text[n++] = (char)c;
		if (line && c == '\n') break;
	}
	UNLOCK_INPUT();
	*length = (int64_t)n;
	return text;
}

// Programs.
#define STREAMS 2
#define CHUNK 16384

#if defined(_WIN32)

typedef struct {
	HANDLE process;
	struct { HANDLE pipe; OVERLAPPED state; int reading; uint8_t *data; } from[STREAMS];
	int last;
} Running;

static int error_code(DWORD e) {
	switch (e) {
	case ERROR_SUCCESS:             return OTHER; // it failed, but does not say why
	case ERROR_FILE_NOT_FOUND:
	case ERROR_PATH_NOT_FOUND:
	case ERROR_INVALID_DRIVE:
	case ERROR_BAD_NETPATH:
	case ERROR_BAD_NET_NAME:        return NOT_FOUND;
	case ERROR_ACCESS_DENIED:
	case ERROR_SHARING_VIOLATION:
	case ERROR_ELEVATION_REQUIRED:  return PERMISSION_DENIED;
	case ERROR_INVALID_NAME:
	case ERROR_FILENAME_EXCED_RANGE:
	case ERROR_NO_UNICODE_TRANSLATION: return INVALID_ARGUMENT;
	}
	return OTHER;
}

// Text that grows. After `failed` nothing more is added.
typedef struct { wchar_t *data; size_t len, room; int failed; } Text;
static void put(Text *t, wchar_t c, size_t times) {
	while (!t->failed && t->room - t->len < times) {
		size_t room = t->room * 2 + times + 64;
		wchar_t *more = realloc(t->data, room * sizeof *more);
		if (more == NULL) { t->failed = 1; return; }
		t->data = more;
		t->room = room;
	}
	if (t->failed) return;
	for (size_t i = 0; i < times; i++) t->data[t->len++] = c;
}
static void put_all(Text *t, const wchar_t *s, size_t n) { for (size_t i = 0; i < n; i++) put(t, s[i], 1); }

// Quoted so that CommandLineToArgvW and Microsoft's C library read back the same text: backslashes
// mean themselves, except in front of a quote, where each of them has to be written twice.
static void put_argument(Text *t, const wchar_t *s) {
	if (*s != 0 && wcspbrk(s, L" \t\n\v\"") == NULL) { put_all(t, s, wcslen(s)); return; }
	put(t, L'"', 1);
	for (;; s++) {
		size_t slashes = 0;
		while (*s == L'\\') { s++; slashes++; }
		if (*s == 0) { put(t, L'\\', slashes * 2); break; }
		put(t, L'\\', *s == L'"' ? slashes * 2 + 1 : slashes);
		put(t, *s, 1);
	}
	put(t, L'"', 1);
}

static int ends_with(const wchar_t *s, size_t n, const wchar_t *end) {
	size_t m = wcslen(end);
	return n >= m && _wcsnicmp(s + n - m, end, m) == 0;
}
// cmd.exe would run these, and it takes command lines apart by rules that no quoting is safe from.
// Windows ignores dots and spaces at the end of a name.
static int is_batch(const wchar_t *path) {
	size_t n = wcslen(path);
	while (n > 0 && (path[n-1] == L'.' || path[n-1] == L' ')) n--;
	return ends_with(path, n, L".bat") || ends_with(path, n, L".cmd");
}

static wchar_t *full_path(const wchar_t *path) {
	DWORD room = GetFullPathNameW(path, 0, NULL, NULL);
	wchar_t *full = room > 0 ? malloc(room * sizeof *full) : NULL;
	DWORD n = full != NULL ? GetFullPathNameW(path, room, full, NULL) : 0;
	if (n > 0 && n < room) return full;
	free(full);
	return NULL;
}
// The file `directory`\`name`, with `.exe` added or as it is; NULL if there is none.
static wchar_t *look_for(const wchar_t *directory, size_t n, const wchar_t *name) {
	for (int exact = ends_with(name, wcslen(name), L".exe"); exact < 2; exact++) {
		Text t = {0};
		put_all(&t, directory, n);
		if (n > 0 && directory[n-1] != L'\\' && directory[n-1] != L'/') put(&t, L'\\', 1);
		put_all(&t, name, wcslen(name));
		if (!exact) put_all(&t, L".exe", 4);
		put(&t, 0, 1);
		wchar_t *full = t.failed ? NULL : full_path(t.data);
		free(t.data);
		DWORD a = full != NULL ? GetFileAttributesW(full) : INVALID_FILE_ATTRIBUTES;
		if (a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY)) return full;
		free(full);
	}
	return NULL;
}
// A name with a directory is a path. Any other is looked for in the directories of PATH, and nowhere else.
static wchar_t *find_program(const wchar_t *name) {
	if (wcspbrk(name, L"/\\:") != NULL) return look_for(L"", 0, name);
	char *variable = os_get_env("PATH");
	wchar_t *path = variable != NULL ? wide(variable) : NULL, *found = NULL;
	free(variable);
	for (const wchar_t *p = path; p != NULL && found == NULL;) {
		Text directory = {0};
		int quoted = 0;
		for (; *p != 0 && (quoted || *p != L';'); p++) if (*p == L'"') quoted = !quoted; else put(&directory, *p, 1);
		if (directory.len > 0 && !directory.failed) found = look_for(directory.data, directory.len, name);
		free(directory.data);
		p = *p != 0 ? p + 1 : NULL;
	}
	free(path);
	return found;
}

// A pipe whose reading end can be waited for along with others: the unnamed ones cannot.
static int make_pipe(HANDLE *from, HANDLE *to) {
	static volatile LONG64 count;
	SECURITY_ATTRIBUTES inherited = {sizeof inherited, NULL, TRUE};
	DWORD e = ERROR_SUCCESS;
	for (int tries = 0; tries < 16; tries++) {
		wchar_t name[96];
		swprintf(name, sizeof name / sizeof *name, L"\\\\.\\pipe\\safe-odin-%lu-%lx-%lx", (unsigned long)GetCurrentProcessId(),
			(unsigned long)InterlockedIncrement64(&count), (unsigned long)GetTickCount());
		*from = CreateNamedPipeW(name, PIPE_ACCESS_INBOUND | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE,
			PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS, 1, CHUNK, CHUNK, 0, NULL);
		if (*from == INVALID_HANDLE_VALUE) { e = GetLastError(); continue; }
		*to = CreateFileW(name, GENERIC_WRITE | FILE_READ_ATTRIBUTES, 0, &inherited, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
		if (*to != INVALID_HANDLE_VALUE) return NONE;
		e = GetLastError(); // someone else was faster to connect
		CloseHandle(*from);
	}
	*from = *to = INVALID_HANDLE_VALUE;
	return error_code(e);
}

static void stop_reading(Running *r, int i) {
	if (r->from[i].pipe == NULL) return;
	if (r->from[i].reading) {
		DWORD n;
		CancelIoEx(r->from[i].pipe, &r->from[i].state);
		GetOverlappedResult(r->from[i].pipe, &r->from[i].state, &n, TRUE); // until then the buffer is in use
	}
	CloseHandle(r->from[i].pipe);
	if (r->from[i].state.hEvent != NULL) CloseHandle(r->from[i].state.hEvent);
	free(r->from[i].data);
	memset(&r->from[i], 0, sizeof r->from[i]);
}

// The program inherits the handles of `standard` and no others, whatever else is inheritable.
static int create(const wchar_t *program, wchar_t *line, HANDLE standard[3], HANDLE *process) {
	STARTUPINFOEXW start = {0};
	PROCESS_INFORMATION info = {0};
	HANDLE handles[3];
	SIZE_T count = 0, size = 0;
	for (int i = 0; i < 3; i++) if (standard[i] != NULL) handles[count++] = standard[i];
	start.StartupInfo.cb = sizeof start;
	start.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
	start.StartupInfo.hStdInput = standard[0];
	start.StartupInfo.hStdOutput = standard[1];
	start.StartupInfo.hStdError = standard[2];
	InitializeProcThreadAttributeList(NULL, 1, 0, &size);
	LPPROC_THREAD_ATTRIBUTE_LIST list = malloc(size);
	if (list == NULL) return OTHER;
	if (!InitializeProcThreadAttributeList(list, 1, 0, &size)) { free(list); return OTHER; }
	int code = NONE;
	if (count > 0 && !UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, handles, count * sizeof *handles, NULL, NULL)) code = error_code(GetLastError());
	start.lpAttributeList = list;
	if (code == NONE && !CreateProcessW(program, line, NULL, NULL, count > 0, EXTENDED_STARTUPINFO_PRESENT, NULL, NULL, &start.StartupInfo, &info)) code = error_code(GetLastError());
	DeleteProcThreadAttributeList(list);
	free(list);
	if (code != NONE) return code;
	CloseHandle(info.hThread);
	*process = info.hProcess;
	return NONE;
}

// What was read ahead of a file belongs to the program.
static void give_back_input(void) {
	if (!TryAcquireSRWLockExclusive(&input)) return;
	if (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) == FILE_TYPE_DISK) {
		__int64 at = _ftelli64(stdin);
		if (at >= 0) { fflush(stdin); _lseeki64(_fileno(stdin), at, SEEK_SET); }
	}
	ReleaseSRWLockExclusive(&input);
}

static int start(const char *args, int count, int streams, Running *r) {
	int code = NONE;
	Text line = {0};
	wchar_t *program = NULL;
	for (int i = 0; i < count && code == NONE; i++) {
		wchar_t *text = wide(args);
		args += strlen(args) + 1;
		if (text == NULL) code = INVALID_ARGUMENT;
		else if (i > 0) { put(&line, L' ', 1); put_argument(&line, text); }
		// The name is read by simpler rules: it ends at the next quote, and backslashes mean nothing.
		else if (text[0] == 0 || wcschr(text, L'"') != NULL || is_batch(text)) code = INVALID_ARGUMENT;
		else if ((program = find_program(text)) == NULL) code = NOT_FOUND;
		else if (is_batch(program)) code = INVALID_ARGUMENT;
		else { put(&line, L'"', 1); put_all(&line, text, wcslen(text)); put(&line, L'"', 1); }
		free(text);
	}
	put(&line, 0, 1);
	if (code == NONE && line.failed) code = OTHER;
	if (code == NONE && line.len > 32767) code = INVALID_ARGUMENT; // more than Windows can pass on

	// Copies that can be inherited; the program gets nothing where there is nothing.
	HANDLE standard[3] = {0}, own = GetCurrentProcess();
	for (int i = 0; i < 3 && code == NONE; i++) {
		if (i > 0 && streams > 0) {
			if (i == 2 && streams == 1) {
				if (!DuplicateHandle(own, standard[1], own, &standard[2], 0, TRUE, DUPLICATE_SAME_ACCESS)) code = error_code(GetLastError());
				continue;
			}
			HANDLE from, to;
			if ((code = make_pipe(&from, &to)) != NONE) continue;
			standard[i] = to;
			r->from[i-1].pipe = from;
			r->from[i-1].data = malloc(CHUNK);
			r->from[i-1].state.hEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
			if (r->from[i-1].data == NULL || r->from[i-1].state.hEvent == NULL) code = OTHER;
			continue;
		}
		HANDLE h = GetStdHandle(i == 0 ? STD_INPUT_HANDLE : i == 1 ? STD_OUTPUT_HANDLE : STD_ERROR_HANDLE);
		if (h == NULL || h == INVALID_HANDLE_VALUE || !DuplicateHandle(own, h, own, &standard[i], 0, TRUE, DUPLICATE_SAME_ACCESS)) standard[i] = NULL;
	}
	if (code == NONE) code = create(program, line.data, standard, &r->process);
	for (int i = 0; i < 3; i++) if (standard[i] != NULL) CloseHandle(standard[i]);
	free(program);
	free(line.data);
	return code;
}

int64_t os_read(void *running, uint8_t *to, int64_t size, int *stream) {
	Running *r = running;
	for (;;) {
		HANDLE events[STREAMS];
		int which[STREAMS];
		DWORD count = 0;
		for (int k = 1; k <= STREAMS; k++) {
			int i = (r->last + k) % STREAMS;
			if (r->from[i].pipe != NULL && !r->from[i].reading) {
				DWORD want = size < CHUNK ? (DWORD)size : CHUNK;
				if (ReadFile(r->from[i].pipe, r->from[i].data, want, NULL, &r->from[i].state) || GetLastError() == ERROR_IO_PENDING) r->from[i].reading = 1;
				else stop_reading(r, i); // the end: no one can write to it any more
			}
			if (r->from[i].pipe != NULL) { events[count] = r->from[i].state.hEvent; which[count++] = i; }
		}
		if (count == 0) return 0;
		DWORD ready = WaitForMultipleObjects(count, events, FALSE, INFINITE) - WAIT_OBJECT_0, n = 0;
		int i = which[ready < count ? ready : 0];
		BOOL read = GetOverlappedResult(r->from[i].pipe, &r->from[i].state, &n, TRUE);
		r->from[i].reading = 0;
		if (!read) { stop_reading(r, i); continue; }
		if (n == 0) continue; // someone wrote nothing
		memcpy(to, r->from[i].data, n);
		r->last = *stream = i;
		return n;
	}
}

int64_t os_finish(void *running) {
	Running *r = running;
	DWORD status = 0;
	for (int i = 0; i < STREAMS; i++) stop_reading(r, i);
	int known = WaitForSingleObject(r->process, INFINITE) == WAIT_OBJECT_0 && GetExitCodeProcess(r->process, &status);
	CloseHandle(r->process);
	free(r);
	return known ? (int64_t)status : -1;
}

#else

typedef struct {
	pid_t process;
	int from[STREAMS]; // -1 when there is nothing more to read
	int last;
} Running;

// Programs started by other threads must not get hold of a pipe, or it would stay open. Its ends stay
// clear of the standard descriptors, which may be free but are about to be replaced in the program.
static int make_pipe(int ends[2]) {
#if defined(__APPLE__)
	if (pipe(ends) != 0) { ends[0] = ends[1] = -1; return OTHER; }
#else
	if (pipe2(ends, O_CLOEXEC) != 0) { ends[0] = ends[1] = -1; return OTHER; }
#endif
	int failed = 0;
	for (int i = 0; i < 2; i++) {
#if defined(__APPLE__)
		if (ends[i] > 2) { fcntl(ends[i], F_SETFD, FD_CLOEXEC); continue; }
#else
		if (ends[i] > 2) continue;
#endif
		int higher = fcntl(ends[i], F_DUPFD_CLOEXEC, 3);
		close(ends[i]);
		ends[i] = higher;
		failed |= higher < 0;
	}
	return failed ? OTHER : NONE;
}

// What was read ahead belongs to the program, if the input can go back.
static void give_back_input(void) {
	if (ftrylockfile(stdin) != 0) return;
	if (lseek(0, 0, SEEK_CUR) >= 0) fflush(stdin);
	funlockfile(stdin);
}

static int start(const char *args, int count, int streams, Running *r) {
	// Someone may have started this program with orders to forget its children.
	struct sigaction children;
	if (sigaction(SIGCHLD, NULL, &children) == 0 && children.sa_handler == SIG_IGN) {
		children.sa_handler = SIG_DFL;
		sigaction(SIGCHLD, &children, NULL);
	}
	int to[STREAMS] = {-1, -1}, code = NONE;
	r->from[0] = r->from[1] = -1;
	char **argv = calloc((size_t)count + 1, sizeof *argv);
	if (argv == NULL) return OTHER;
	for (int i = 0; i < count; i++) { argv[i] = (char *)args; args += strlen(args) + 1; }
	for (int i = 0; i < streams && code == NONE; i++) {
		int ends[2];
		code = make_pipe(ends);
		r->from[i] = ends[0];
		to[i] = ends[1];
	}
	if (code == NONE) {
		short flags = 0;
		posix_spawnattr_t attributes;
		posix_spawn_file_actions_t actions;
		posix_spawnattr_init(&attributes);
		posix_spawn_file_actions_init(&actions);
#if defined(__APPLE__)
		flags = POSIX_SPAWN_CLOEXEC_DEFAULT;
		for (int i = 0; i < (streams > 0 ? 1 : 3); i++) if (fcntl(i, F_GETFD) >= 0) posix_spawn_file_actions_addinherit_np(&actions, i);
#endif
		posix_spawnattr_setflags(&attributes, flags);
		if (streams > 0) {
			posix_spawn_file_actions_adddup2(&actions, to[0], 1);
			posix_spawn_file_actions_adddup2(&actions, to[streams-1], 2);
		}
		pthread_mutex_lock(&environment);
		int e = posix_spawnp(&r->process, argv[0], &actions, &attributes, argv, environ);
		pthread_mutex_unlock(&environment);
		posix_spawnattr_destroy(&attributes);
		posix_spawn_file_actions_destroy(&actions);
		code = e == 0 ? NONE : e == ENOENT || e == ENOTDIR ? NOT_FOUND : e == EACCES || e == EPERM ? PERMISSION_DENIED : OTHER;
	}
	free(argv);
	for (int i = 0; i < STREAMS; i++) {
		if (to[i] >= 0) close(to[i]);
		if (code != NONE && r->from[i] >= 0) close(r->from[i]);
	}
	return code;
}

int64_t os_read(void *running, uint8_t *to, int64_t size, int *stream) {
	Running *r = running;
	while (r->from[0] >= 0 || r->from[1] >= 0) {
		struct pollfd wait[STREAMS]; // descriptors below zero are passed over
		for (int i = 0; i < STREAMS; i++) wait[i] = (struct pollfd){r->from[i], POLLIN, 0};
		if (poll(wait, STREAMS, -1) < 0) {
			if (errno == EINTR || errno == EAGAIN) continue;
			return 0;
		}
		for (int k = 1; k <= STREAMS; k++) {
			int i = (r->last + k) % STREAMS;
			if (r->from[i] < 0 || wait[i].revents == 0) continue;
			ssize_t n = read(r->from[i], to, (size_t)size);
			if (n < 0 && errno == EINTR) continue;
			if (n > 0) { r->last = *stream = i; return n; }
			close(r->from[i]);
			r->from[i] = -1;
		}
	}
	return 0;
}

int64_t os_finish(void *running) {
	Running *r = running;
	int status = 0, known = 1;
	for (int i = 0; i < STREAMS; i++) if (r->from[i] >= 0) close(r->from[i]);
	while (known && waitpid(r->process, &status, 0) < 0) if (errno != EINTR) known = 0;
	free(r);
	return !known ? -1 : WIFEXITED(status) ? WEXITSTATUS(status) : WIFSIGNALED(status) ? 128 + WTERMSIG(status) : -1;
}

#endif

// Starts a program. `args` holds `count` texts, each ending in a zero byte; the first is its name.
// With one stream, `os_read` gets what the program writes to standard output and standard error; with
// two, it gets both apart; with none, the program writes where this one does. After success, `os_finish`
// has to follow. os_read: how many bytes of which stream were read, 0 at the end of all of them.
// os_finish: waits for the program and returns its exit code; 128 and the signal's number if one ended
// it, -1 if that cannot be told.
int os_start(const char *args, int count, int streams, void **running) {
	// Not fflush(NULL): it would wait for a thread that is waiting for input.
	fflush(stdout);
	fflush(stderr);
	give_back_input();
	Running *r = calloc(1, sizeof *r);
	if (r == NULL) return OTHER;
	int code = start(args, count, streams, r);
#if defined(_WIN32)
	if (code != NONE) for (int i = 0; i < STREAMS; i++) stop_reading(r, i);
#endif
	if (code != NONE) { free(r); r = NULL; }
	*running = r;
	return code;
}
