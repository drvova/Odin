#include "checksum.h"

unsigned digest(const unsigned char *data, size_t len) {
	unsigned a = 1, b = 0;
	for (size_t i = 0; i < len; i++) {
		a = (a + data[i]) % 65521;
		b = (b + a) % 65521;
	}
	return b << 16 | a;
}
