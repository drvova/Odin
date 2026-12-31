#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

struct stats { int count, capacity; int64_t sum; };

static int live;

bool vault_put(int64_t *slots, int capacity, int *count, int64_t value) {
	if (*count >= capacity) return false;
	slots[(*count)++] = value;
	return true;
}

struct stats vault_stats(const int64_t *slots, int capacity, int count) {
	struct stats s = {.count = count, .capacity = capacity};
	for (int i = 0; i < count; i++) s.sum += slots[i];
	return s;
}

void *vault_open(void) { live++; return malloc(16); }
void vault_close(void *handle) { live--; free(handle); }
int vault_live(void) { return live; }
