// Run-time support for Safe Odin programs, placed in front of the generated code. No function here
// has undefined behaviour for any argument that safe code can produce.
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#else
#define _POSIX_C_SOURCE 200809L
#endif
#include <float.h>
#include <inttypes.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <pthread.h>
#endif

typedef struct { const uint8_t *data; int64_t len; } odin_string;
typedef void (*odin_fn)(void);

// Every owned allocation is counted. Debug and test builds check that none is left at exit.
static _Atomic int64_t __odin_live_allocs;

[[noreturn]] static void odin_panic(const char *message, const char *file, int line) {
	fflush(stdout);
	fprintf(stderr, "panic: %s at %s:%d\n", message, file, line);
	fflush(stderr);
	_Exit(101);
}
[[noreturn]] static void odin_panic_string(const char *kind, odin_string s, const char *file, int line) {
	fflush(stdout);
	fprintf(stderr, "panic: %s%s", kind, kind[0] && s.len > 0 ? ": " : "");
	if (s.len > 0) fwrite(s.data, 1, (size_t)s.len, stderr);
	fprintf(stderr, " at %s:%d\n", file, line);
	fflush(stderr);
	_Exit(101);
}
static inline void odin_bounds_check(int64_t index, int64_t len, const char *file, int line) {
	if (index < 0 || index >= len) {
		char message[96];
		snprintf(message, sizeof message, "index out of bounds: index %" PRId64 ", length %" PRId64, index, len);
		odin_panic(message, file, line);
	}
}
static inline void odin_bounds_check_unsigned(uint64_t index, int64_t len, const char *file, int line) {
	if (index >= (uint64_t)len) {
		char message[96];
		snprintf(message, sizeof message, "index out of bounds: index %" PRIu64 ", length %" PRId64, index, len);
		odin_panic(message, file, line);
	}
}
// Bounds of unsigned types beyond INT64_MAX: too large for anything, whatever the length is.
static inline int64_t odin_slice_bound(uint64_t bound, const char *file, int line) {
	if (bound > INT64_MAX) {
		char message[96];
		snprintf(message, sizeof message, "slice out of bounds: bound %" PRIu64 " is too large", bound);
		odin_panic(message, file, line);
	}
	return (int64_t)bound;
}
static inline void odin_slice_check(int64_t lo, int64_t hi, int64_t len, const char *file, int line) {
	if (lo < 0 || hi < lo || hi > len) {
		char message[128];
		snprintf(message, sizeof message, "slice out of bounds: [%" PRId64 ":%" PRId64 "], length %" PRId64, lo, hi, len);
		odin_panic(message, file, line);
	}
}
static inline void odin_nil_check(bool ok, const char *file, int line) {
	if (!ok) odin_panic("nil pointer dereference", file, line);
}

// Integers. Wrapping operators are computed in uint64_t by the generated code itself.
static inline int64_t odin_div(int64_t a, int64_t b, int64_t min, const char *file, int line) {
	if (b == 0) odin_panic("division by zero", file, line);
	if (b == -1 && a == min) odin_panic("division overflow", file, line);
	return a / b;
}
static inline int64_t odin_mod(int64_t a, int64_t b, int64_t min, const char *file, int line) {
	if (b == 0) odin_panic("division by zero", file, line);
	if (b == -1 && a == min) odin_panic("division overflow", file, line);
	return a % b;
}
static inline int64_t odin_mod_mod(int64_t a, int64_t b, int64_t min, const char *file, int line) {
	int64_t r = odin_mod(a, b, min, file, line);
	return r != 0 && (r < 0) != (b < 0) ? r + b : r;
}
static inline uint64_t odin_udiv(uint64_t a, uint64_t b, const char *file, int line) {
	if (b == 0) odin_panic("division by zero", file, line);
	return a / b;
}
static inline uint64_t odin_umod(uint64_t a, uint64_t b, const char *file, int line) {
	if (b == 0) odin_panic("division by zero", file, line);
	return a % b;
}
static inline uint64_t odin_shift_count(int64_t n, const char *file, int line) {
	if (n < 0) odin_panic("negative shift count", file, line);
	return (uint64_t)n;
}
// Shifting by the width or more moves every bit out.
static inline uint64_t odin_shl(uint64_t a, uint64_t n, uint64_t bits) { return n >= bits ? 0 : a << n; }
static inline uint64_t odin_shr(uint64_t a, uint64_t n, uint64_t bits) { return n >= bits ? 0 : a >> n; }
static inline int64_t odin_sar(int64_t a, uint64_t n, uint64_t bits) {
	if (n >= bits) n = bits - 1;
	return a < 0 ? (int64_t)~(~(uint64_t)a >> n) : (int64_t)((uint64_t)a >> n);
}
// Saturating; not-a-number becomes 0. `hi` is the first value too large, a power of two.
static inline int64_t odin_float_to_int(double v, double lo, double hi, int64_t min, int64_t max) {
	return v != v ? 0 : v < lo ? min : v >= hi ? max : (int64_t)v;
}
static inline uint64_t odin_float_to_uint(double v, double hi, uint64_t max) {
	return v != v || v <= 0 ? 0 : v >= hi ? max : (uint64_t)v;
}

static inline int odin_compare(odin_string a, odin_string b) {
	int64_t n = a.len < b.len ? a.len : b.len;
	int c = n > 0 ? memcmp(a.data, b.data, (size_t)n) : 0;
	return c != 0 ? c : (a.len > b.len) - (a.len < b.len);
}

// Memory.
static void *odin_alloc(int64_t count, size_t size, const char *file, int line) {
	if (count < 0) odin_panic("negative length", file, line);
	if (count == 0) return nullptr;
	void *p = calloc((size_t)count, size); // checks count*size for overflow
	if (p == nullptr) odin_panic("out of memory", file, line);
	atomic_fetch_add_explicit(&__odin_live_allocs, 1, memory_order_relaxed);
	return p;
}
static void odin_free(void *p) {
	if (p == nullptr) return;
	atomic_fetch_sub_explicit(&__odin_live_allocs, 1, memory_order_relaxed);
	free(p);
}
// Strings are plain values that anything may keep, so text made at run time lives until exit. The
// blocks form a list, which is all that ever happens to them.
static _Atomic uintptr_t __odin_permanent;
static odin_string odin_keep(const void *data, size_t size) {
	if (size == 0) return (odin_string){};
	uintptr_t *block = size > INT64_MAX/2 ? nullptr : malloc(sizeof *block + size);
	if (block == nullptr) odin_panic("out of memory", "a string", 0);
	uintptr_t next = atomic_load(&__odin_permanent);
	do *block = next; while (!atomic_compare_exchange_weak(&__odin_permanent, &next, (uintptr_t)block));
	memcpy(block + 1, data, size);
	return (odin_string){(uint8_t *)(block + 1), (int64_t)size};
}

// The command line.
static int odin_argc;
static char **odin_argv;
int64_t odin_arg_count(void) { return odin_argc; }
const char *odin_arg(int64_t i) { return i >= 0 && i < odin_argc ? odin_argv[i] : ""; }

// Makes room for `extra` more elements.
static void *odin_grow(void *data, int64_t len, int64_t *cap, int64_t extra, size_t size, const char *file, int line) {
	if (extra <= *cap - len) return data;
	if (len > INT64_MAX/4 - extra) odin_panic("out of memory", file, line);
	int64_t want = len + extra;
	if (want < *cap*2) want = *cap*2;
	if (want < 4) want = 4;
	void *p = odin_alloc(want, size, file, line);
	if (len > 0) memcpy(p, data, (size_t)len*size);
	odin_free(data);
	*cap = want;
	return p;
}

// Threads.
typedef struct { void (*run)(void *); void *box; } odin_thread_start;
#if defined(_WIN32)
typedef HANDLE odin_thread_handle;
static DWORD WINAPI odin_thread_main(LPVOID arg) { odin_thread_start s = *(odin_thread_start *)arg; odin_free(arg); s.run(s.box); return 0; }
static bool odin_thread_create(odin_thread_handle *h, odin_thread_start *s) { *h = CreateThread(nullptr, 0, odin_thread_main, s, 0, nullptr); return *h != nullptr; }
static void odin_thread_wait(odin_thread_handle h) { WaitForSingleObject(h, INFINITE); CloseHandle(h); }
#else
typedef pthread_t odin_thread_handle;
static void *odin_thread_main(void *arg) { odin_thread_start s = *(odin_thread_start *)arg; odin_free(arg); s.run(s.box); return nullptr; }
static bool odin_thread_create(odin_thread_handle *h, odin_thread_start *s) { return pthread_create(h, nullptr, odin_thread_main, s) == 0; }
static void odin_thread_wait(odin_thread_handle h) { pthread_join(h, nullptr); }
#endif
typedef odin_thread_handle *odin_thread;

static odin_thread odin_spawn(void (*run)(void *), void *box, const char *file, int line) {
	odin_thread_start *s = odin_alloc(1, sizeof *s, file, line);
	odin_thread t = odin_alloc(1, sizeof *t, file, line);
	*s = (odin_thread_start){run, box};
	if (!odin_thread_create(t, s)) odin_panic("cannot create a thread", file, line);
	return t;
}
static void odin_join(odin_thread *t) {
	if (*t == nullptr) return;
	odin_thread_wait(**t);
	odin_free(*t);
	*t = nullptr;
}

// Printing builds the whole text first, so that lines from different threads do not mix.
typedef struct { char *data; size_t len, cap; } odin_text;

static void odin_put(odin_text *t, const void *data, size_t n) {
	if (n == 0) return;
	if (t->cap - t->len < n) {
		size_t cap = t->cap*2 + n + 64;
		char *p = realloc(t->data, cap);
		if (p == nullptr) odin_panic("out of memory", "print", 0);
		t->data = p;
		t->cap = cap;
	}
	memcpy(t->data + t->len, data, n);
	t->len += n;
}
static inline void odin_puts(odin_text *t, const char *s) { odin_put(t, s, strlen(s)); }
static void odin_put_int(odin_text *t, int64_t v) { char b[32]; snprintf(b, sizeof b, "%" PRId64, v); odin_puts(t, b); }
static void odin_put_uint(odin_text *t, uint64_t v) { char b[32]; snprintf(b, sizeof b, "%" PRIu64, v); odin_puts(t, b); }
static void odin_put_bool(odin_text *t, bool v) { odin_puts(t, v ? "true" : "false"); }
static void odin_put_float(odin_text *t, double v, bool single) {
	char b[64];
	int digits = 1, exponent = 0;
	if (v != v) { odin_puts(t, "NaN"); return; }
	if (v > DBL_MAX || v < -DBL_MAX) { odin_puts(t, v > 0 ? "+Inf" : "-Inf"); return; }
	// The shortest text that reads back as the same value.
	for (; digits <= 17; digits++) {
		snprintf(b, sizeof b, "%.*e", digits - 1, v);
		if (single ? strtof(b, nullptr) == (float)v : strtod(b, nullptr) == v) break;
		// Below a power of two numbers lie closer together, so the next text up can be the one that fits.
		uint64_t bits;
		memcpy(&bits, &v, sizeof bits);
		if (v == 0 || bits << 12 != 0) continue;
		uint64_t all = 0;
		for (const char *c = b; *c != 'e'; c++) if (*c >= '0' && *c <= '9') all = all * 10 + (uint64_t)(*c - '0');
		char up[32], other[64];
		snprintf(up, sizeof up, "%" PRIu64, all + 1);
		if ((int)strlen(up) != digits) continue;
		snprintf(other, sizeof other, "%s%c%s%s%s", v < 0 ? "-" : "", up[0], digits > 1 ? "." : "", up + 1, strchr(b, 'e'));
		if (single ? strtof(other, nullptr) != (float)v : strtod(other, nullptr) != v) continue;
		memcpy(b, other, sizeof b);
		break;
	}
	exponent = atoi(strchr(b, 'e') + 1);
	if (exponent >= -4 && exponent < 6) snprintf(b, sizeof b, "%.*f", digits - 1 > exponent ? digits - 1 - exponent : 0, strtod(b, nullptr));
	odin_puts(t, b);
}
static void odin_put_fixed(odin_text *t, double v, int digits) {
	if (v != v || v - v != 0) { odin_put_float(t, v, false); return; }
	char b[512]; // 309 digits, a sign, a point and at most 100 more
	snprintf(b, sizeof b, "%.*f", digits, v);
	odin_puts(t, b);
}
// At most so many digits, with an exponent if that is not enough room for the number.
static void odin_put_digits(odin_text *t, double v, int digits) {
	if (v != v || v - v != 0) { odin_put_float(t, v, false); return; }
	char b[128];
	snprintf(b, sizeof b, "%.*g", digits, v);
	odin_puts(t, b);
}
static void odin_put_base(odin_text *t, bool negative, uint64_t v, const char *format) {
	char b[32];
	if (negative) { odin_puts(t, "-"); v = 0 - v; }
	snprintf(b, sizeof b, format, v);
	odin_puts(t, b);
}
// Pads what was written from `at` on to `width` characters.
static void odin_pad(odin_text *t, size_t at, size_t width, bool zero, bool left) {
	size_t n = 0;
	for (size_t i = at; i < t->len; i++) n += ((unsigned char)t->data[i] & 0xc0) != 0x80;
	if (n >= width) return;
	for (size_t i = at; zero && i < t->len; i++) if (t->data[i] == 'N' || t->data[i] == 'I') zero = false; // NaN, Inf
	size_t pad = width - n;
	char fill[64];
	memset(fill, zero ? '0' : ' ', sizeof fill);
	for (size_t k = pad; k > 0;) { size_t m = k < sizeof fill ? k : sizeof fill; odin_put(t, fill, m); k -= m; }
	if (left) return;
	if (zero && at < t->len - pad && (t->data[at] == '-' || t->data[at] == '+')) at++;
	memmove(t->data + at + pad, t->data + at, t->len - at - pad);
	memset(t->data + at, zero ? '0' : ' ', pad);
}
static void odin_put_rune(odin_text *t, int32_t r) {
	uint32_t c = (uint32_t)r;
	if (c > 0x10ffff || (c >= 0xd800 && c < 0xe000)) c = 0xfffd;
	uint8_t b[4];
	size_t n = c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
	if (n == 1) b[0] = (uint8_t)c;
	for (size_t i = n; n > 1 && i-- > 0;) {
		b[i] = (uint8_t)(i > 0 ? 0x80 | (c & 0x3f) : (0xf00u >> n & 0xf0) | c);
		c >>= 6;
	}
	odin_put(t, b, n);
}
static void odin_put_string(odin_text *t, odin_string s) { if (s.len > 0) odin_put(t, s.data, (size_t)s.len); }
static void odin_put_quoted(odin_text *t, odin_string s) {
	static const char names[] = "abtnvfr"; // 7 to 13
	odin_puts(t, "\"");
	for (int64_t i = 0; i < s.len; i++) {
		uint8_t c = s.data[i];
		char b[8];
		if (c == '"' || c == '\\') snprintf(b, sizeof b, "\\%c", c);
		else if (c >= 7 && c <= 13) snprintf(b, sizeof b, "\\%c", names[c-7]);
		else if (c == 27) snprintf(b, sizeof b, "\\e");
		else if (c < 32 || c == 127) snprintf(b, sizeof b, "\\x%02x", c);
		else if (c < 128) { odin_put(t, &s.data[i], 1); continue; }
		else {
			// Whole characters stay as they are, everything else is shown byte by byte.
			int64_t n = c < 0xc2 ? 1 : c < 0xe0 ? 2 : c < 0xf0 ? 3 : c < 0xf5 ? 4 : 1;
			uint32_t r = n == 2 ? c & 31u : n == 3 ? c & 15u : c & 7u;
			bool whole = n > 1 && i + n <= s.len;
			for (int64_t k = 1; whole && k < n; k++) { whole = (s.data[i+k] & 0xc0) == 0x80; r = r << 6 | (s.data[i+k] & 63u); }
			if (whole && (n < 3 || r >= 0x800) && (n < 4 || (r >= 0x10000 && r <= 0x10ffff)) && (r < 0xd800 || r > 0xdfff)) {
				if (r >= 0xa0) { odin_put(t, &s.data[i], (size_t)n); i += n - 1; continue; }
				snprintf(b, sizeof b, "\\u%04x", (unsigned)r);
				i += n - 1;
			} else snprintf(b, sizeof b, "\\x%02x", c);
		}
		odin_puts(t, b);
	}
	odin_puts(t, "\"");
}
static void odin_put_cstring(odin_text *t, const char *s) { odin_puts(t, s != nullptr ? s : "<nil>"); }
static void odin_put_pointer(odin_text *t, uint64_t v) { char b[32]; snprintf(b, sizeof b, "0x%" PRIX64, v); odin_puts(t, b); }
static void odin_show(odin_text *t, FILE *f) {
	if (t->len > 0) fwrite(t->data, 1, t->len, f);
	free(t->data);
}

static void odin_text_append(odin_text *t, uint8_t **data, int64_t *len, int64_t *cap, const char *file, int line) {
	if (t->len > 0) {
		*data = odin_grow(*data, *len, cap, (int64_t)t->len, 1, file, line);
		memcpy(*data + *len, t->data, t->len);
		*len += (int64_t)t->len;
	}
	free(t->data);
}

static void odin_finish(void) {
	fflush(stdout);
#if ODIN_CHECK_LEAKS
	int64_t left = atomic_load(&__odin_live_allocs);
	if (left != 0) {
		fprintf(stderr, "panic: %" PRId64 " allocations are still live at exit\n", left);
		_Exit(101);
	}
#endif
}
