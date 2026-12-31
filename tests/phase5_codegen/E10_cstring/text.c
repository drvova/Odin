#include <ctype.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

int parse_number(const char *s, size_t len, int64_t *out) {
	int64_t v = 0;
	if (len == 0) return 1;
	for (size_t i = 0; i < len; i++) {
		if (!isdigit((unsigned char)s[i])) return 2;
		if (v > (INT64_MAX - (s[i] - '0')) / 10) return 3;
		v = v * 10 + (s[i] - '0');
	}
	*out = v;
	return 0;
}

const char *upper(char *s, size_t len) {
	for (size_t i = 0; i < len; i++) s[i] = (char)toupper((unsigned char)s[i]);
	return s;
}

const char *name_of(int code) {
	static const char *names[] = {"fine", "empty", "not a digit"};
	return names[code];
}

size_t length(const char *s) { return strlen(s); }
