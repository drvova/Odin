#include <stddef.h>

unsigned digest(const unsigned char *data, size_t len) {
	unsigned sum = 0;
	for (size_t i = 0; i < len; i++) sum += data[i];
	return sum;
}
