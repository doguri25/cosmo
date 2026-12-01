// LD_PRELOAD shim (spec v4.2 §8 measurements, desktop OpenGL only): logs every GL shader compile and
// program link with its wall time, so a perf probe run shows what compiles when (tools/perf/gl_phases.py).
//   gcc -shared -fPIC -O2 -o /tmp/glshim.so tools/perf/glshim.c -ldl
//   GLSHIM_LOG=<file> [GLSHIM_DUMP=<dir>: each distinct shader source once, by hash] LD_PRELOAD=/tmp/glshim.so godot ...
// Godot loads GL through dlsym / glXGetProcAddress, so both are wrapped. Log lines: "C <unix ms> <ms> <source hash>",
// "L <unix ms> <ms> <program hash> <hash of each attached shader's source>" (with GLSHIM_DUMP: the sources, so
// tools/perf/gl_programs.py can tell each program's material code and specialization defines apart).
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdint.h>
typedef unsigned int GLuint; typedef int GLint; typedef unsigned int GLenum; typedef int GLsizei; typedef char GLchar;
static void (*r_compile)(GLuint);
static void (*r_link)(GLuint);
static void (*r_source)(GLuint, GLsizei, const GLchar *const *, const GLint *);
static void (*r_attach)(GLuint, GLuint);
static void *(*r_gpa)(const unsigned char *);
static void *(*r_gpa2)(const unsigned char *);
static FILE *lf;
#define MAXS 200000
static uint32_t shash[MAXS];
static uint32_t phash[MAXS];
static uint32_t pshaders[MAXS][3];
static unsigned char pcount[MAXS];
static double now(void) { struct timespec t; clock_gettime(CLOCK_REALTIME, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static void openlog_(void) { if (!lf) { const char *p = getenv("GLSHIM_LOG"); lf = fopen(p ? p : "/tmp/glshim.log", "w"); setvbuf(lf, NULL, _IOLBF, 0); } }
static void w_source(GLuint s, GLsizei n, const GLchar *const *str, const GLint *len) {
	uint32_t h = 2166136261u; size_t total = 0;
	for (int i = 0; i < n; i++) { size_t l = len && len[i] >= 0 ? (size_t)len[i] : strlen(str[i]); total += l;
		for (size_t k = 0; k < l; k++) { h ^= (unsigned char)str[i][k]; h *= 16777619u; } }
	if (s < MAXS) shash[s] = h;
	const char *d = getenv("GLSHIM_DUMP");
	if (d) { char fn[512]; snprintf(fn, sizeof fn, "%s/%08x.glsl", d, h); FILE *f = fopen(fn, "r"); if (!f) { f = fopen(fn, "w");
		if (f) { for (int i = 0; i < n; i++) { size_t l = len && len[i] >= 0 ? (size_t)len[i] : strlen(str[i]); fwrite(str[i], 1, l, f); } fclose(f); } } else fclose(f); }
	r_source(s, n, str, len);
}
static void w_attach(GLuint p, GLuint s) {
	if (p < MAXS && s < MAXS) { phash[p] = phash[p] * 31u + shash[s]; if (pcount[p] < 3) pshaders[p][pcount[p]++] = shash[s]; }
	r_attach(p, s);
}
static void w_compile(GLuint s) { openlog_(); double t = now(); r_compile(s); fprintf(lf, "C %.3f %.2f %08x\n", t, now() - t, s < MAXS ? shash[s] : 0); }
static void w_link(GLuint p) {
	openlog_(); double t = now(); r_link(p);
	fprintf(lf, "L %.3f %.2f %08x", t, now() - t, p < MAXS ? phash[p] : 0);
	if (p < MAXS) { for (int i = 0; i < pcount[p]; i++) fprintf(lf, " %08x", pshaders[p][i]); pcount[p] = 0; phash[p] = 0; }
	fprintf(lf, "\n");
}
static void *wrap(const char *name, void *real) {
	if (!real) return real;
	if (!strcmp(name, "glCompileShader")) { r_compile = real; return (void *)w_compile; }
	if (!strcmp(name, "glLinkProgram")) { r_link = real; return (void *)w_link; }
	if (!strcmp(name, "glShaderSource")) { r_source = real; return (void *)w_source; }
	if (!strcmp(name, "glAttachShader")) { r_attach = real; return (void *)w_attach; }
	return real;
}
static void *(*real_dlsym)(void *, const char *);
static void *my_gpa(const unsigned char *name) { return wrap((const char *)name, r_gpa(name)); }
static void *my_gpa2(const unsigned char *name) { return wrap((const char *)name, r_gpa2(name)); }
void *dlsym(void *h, const char *name) {
	if (!real_dlsym) real_dlsym = dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.34");
	if (!real_dlsym) real_dlsym = dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.2.5");
	void *r = real_dlsym(h, name);
	if (!r || !name) return r;
	if (!strcmp(name, "glXGetProcAddressARB")) { r_gpa = r; return (void *)my_gpa; }
	if (!strcmp(name, "glXGetProcAddress")) { r_gpa2 = r; return (void *)my_gpa2; }
	return wrap(name, r);
}
