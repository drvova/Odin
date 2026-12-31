#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

struct point { double x, y; };
struct pixel { uint8_t r, g, b; bool visible; int16_t depth; };
struct shape {
	uint8_t tag;
	struct point origin;
	int32_t samples[3];
	struct pixel pixel;
	const char *label;
	struct point *next;
};

struct point translate(struct point p, double dx, double dy) {
	p.x += dx;
	p.y += dy;
	return p;
}

struct pixel invert(struct pixel p) {
	return (struct pixel){.r = 255 - p.r, .g = 255 - p.g, .b = 255 - p.b, .visible = !p.visible, .depth = -p.depth};
}

struct shape grow(struct shape s, int32_t by) {
	s.origin.x += by;
	for (int i = 0; i < 3; i++) s.samples[i] += by * i;
	return s;
}

size_t shape_size(void) { return sizeof(struct shape); }

int count_if(struct point *p, int n, bool (*test)(void *)) {
	int count = 0;
	for (int i = 0; i < n; i++) count += test(&p[i]);
	return count;
}

struct divided { int quotient, remainder; };
struct divided divide(int a, int b) { return (struct divided){a / b, a % b}; }

struct point *moved(struct point *p) {
	p->x += 100;
	return p;
}
