/*
 * gles-deriv-exact: signed dFdx/dFdy checked against the values themselves.
 * Each case draws one 64x64 quad into an RGBA32F target with
 *   o = vec4(f, dFdx(f), dFdy(f), fwidth(f))
 * and the CPU compares, in every 2x2 quad, dFdx with f(right) - f(left) and
 * dFdy with f(bottom) - f(top) (rows going up in GL window space) of the same
 * pair: what a fine derivative is. Prints the worst error per case.
 *
 * Build (on the tablet): gcc -O1 -o gles-deriv-exact gles-deriv-exact.c -lEGL -lGLESv2 -lm
 * Run:   ./gles-deriv-exact [case]   (all cases by default)
 */
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl31.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define W 64

static const char *vs = "#version 310 es\n#extension GL_NV_shader_noperspective_interpolation : require\n"
	"in vec4 a; out highp vec2 p; out highp vec2 q; noperspective out highp vec2 np;"
	"out mediump vec2 m; centroid out highp vec2 c; flat out highp float fl;"
	"void main(){ p = a.xy; q = a.xy * 0.03; np = a.xy; m = a.xy * 0.1; c = a.xy;"
	" fl = a.x; float w = a.z; gl_Position = vec4((a.xy/32.0-1.0)*w, 0, w); gl_PointSize = 32.0; }";

static const char *fs_head = "#version 310 es\n#extension GL_NV_shader_noperspective_interpolation : require\nprecision highp float;\n"
	"in highp vec2 p; in highp vec2 q; noperspective in highp vec2 np; in mediump vec2 m;"
	"centroid in highp vec2 c; flat in highp float fl;"
	"uniform sampler2D t; uniform int n; uniform float u; out vec4 o;\n";

/* persp: 1 = tilted quad (perspective), 2 = 32 px points */
struct tcase { const char *name; const char *body; int persp; int tex; float tol; };
static const struct tcase cases[] = {
	{ "varying", "float f = p.x * 3.0 + p.y * 0.5;", 0, 0, 1e-3 },
	{ "square", "float f = p.x * p.x * 0.01 + p.y * p.x * 0.02;", 0, 0, 1e-3 },
	{ "sin", "float f = sin(q.x * 3.0) * q.y;", 0, 0, 1e-3 },
	{ "fragcoord", "float f = gl_FragCoord.x * gl_FragCoord.y * 0.01;", 0, 0, 1e-3 },
	{ "uniform", "float f = p.x * u + float(n);", 0, 0, 1e-3 },
	{ "flat", "float f = fl + p.y;", 0, 0, 1e-3 },
	{ "perspective", "float f = p.x * p.y * 0.01;", 1, 0, 1e-2 },
	{ "persp-x", "float f = p.x;", 1, 0, 1e-2 },
	{ "persp-y", "float f = p.y;", 1, 0, 1e-2 },
	{ "noperspective", "float f = np.x * np.y * 0.01;", 1, 0, 1e-2 },
	{ "mediump", "mediump float f = m.x * m.y;", 0, 0, 0.15 },
	{ "centroid", "float f = c.x * c.y * 0.01;", 0, 0, 1e-3 },
	{ "texture", "float f = texture(t, p / 64.0 + 0.25 / 128.0).r * 10.0;", 0, 1, 2e-2 },
	{ "texture-dep", "float f = texture(t, vec2(p.x * p.y / 4096.0, 0.5)).g * 10.0;", 0, 1, 2e-2 },
	{ "abs-only", "float f = p.x * p.x * 0.01;", 0, 0, 1e-3 },
	{ "branch-uniform", "float f = p.x; if (u > 0.5) f = p.x * p.y * 0.01; else f = p.y;", 0, 0, 1e-3 },
	{ "branch-divergent", "float f = p.x; if (p.x > 31.0) f = p.x * 0.5; else f = p.x * 2.0;", 0, 0, 1e-3 },
	{ "loop", "float f = p.x; for (int i = 0; i < n; i++) f = f * 1.01 + p.y * 0.1;", 0, 0, 1e-2 },
	{ "pointcoord", "float f = gl_PointCoord.x * 10.0 + gl_PointCoord.y * 3.0;", 2, 0, 1e-3 },
	{ "nested", "float f = dFdx(p.x * p.x * 0.01) * 10.0 + p.y;", 0, 0, 1e-3 },
};
#define NCASES (int)(sizeof(cases) / sizeof(cases[0]))

static GLuint compile(GLenum type, const char *src)
{
	GLuint s = glCreateShader(type);
	glShaderSource(s, 1, &src, 0);
	glCompileShader(s);
	GLint ok;
	glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
	if (!ok) {
		char log[2048];
		glGetShaderInfoLog(s, sizeof log, 0, log);
		printf("compile error: %s\n", log);
	}
	return s;
}

static int run(const struct tcase *tc)
{
	char fs[4096];
	/* "abs-only": the result is used only through abs() */
	if (!strcmp(tc->name, "abs-only"))
		snprintf(fs, sizeof fs, "%svoid main(){ %s o = vec4(f, abs(dFdx(f)), abs(dFdy(f)), fwidth(f)); }",
			 fs_head, tc->body);
	else
		snprintf(fs, sizeof fs, "%svoid main(){ %s o = vec4(f, dFdx(f), dFdy(f), fwidth(f)); }",
			 fs_head, tc->body);
	GLuint prog = glCreateProgram();
	glAttachShader(prog, compile(GL_VERTEX_SHADER, vs));
	glAttachShader(prog, compile(GL_FRAGMENT_SHADER, fs));
	glBindAttribLocation(prog, 0, "a");
	glLinkProgram(prog);
	glUseProgram(prog);
	glUniform1i(glGetUniformLocation(prog, "n"), 3);
	glUniform1f(glGetUniformLocation(prog, "u"), 0.75f);
	glUniform1i(glGetUniformLocation(prog, "t"), 0);

	glClearColor(0, 0, 0, 0);
	glClear(GL_COLOR_BUFFER_BIT);
	/* x, y in pixels; z = clip w (perspective cases tilt the quad) */
	float wl = tc->persp ? 1.0f : 1.0f, wr = tc->persp ? 3.0f : 1.0f;
	float v[] = { 0, 0, wl, 1,  W, 0, wr, 1,  0, W, wl, 1,
		      W, 0, wr, 1,  W, W, wr, 1,  0, W, wl, 1 };
	glEnableVertexAttribArray(0);
	glVertexAttribPointer(0, 4, GL_FLOAT, 0, 0, v);
	if (tc->persp == 2) {
		/* four 32x32 points covering the target */
		float pt[] = { 16, 16, 1, 1,  48, 16, 1, 1,  16, 48, 1, 1,  48, 48, 1, 1 };
		glVertexAttribPointer(0, 4, GL_FLOAT, 0, 0, pt);
		glDrawArrays(GL_POINTS, 0, 4);
	} else
		glDrawArrays(GL_TRIANGLES, 0, 6);
	static float px[W * W * 4];
	glReadPixels(0, 0, W, W, GL_RGBA, GL_FLOAT, px);

	double worst = 0, worst_rel = 0;
	int wx = -1, wy = -1, bad = 0;
	for (int y = 0; y < W; y++)
		for (int x = 0; x < W; x++) {
			float *o = &px[(y * W + x) * 4];
			float *l = &px[(y * W + (x & ~1)) * 4], *r = &px[(y * W + (x | 1)) * 4];
			float *b = &px[((y & ~1) * W + x) * 4], *t = &px[((y | 1) * W + x) * 4];
			double ex = r[0] - l[0], ey = t[0] - b[0];
			if (!strcmp(tc->name, "abs-only")) { ex = fabs(ex); ey = fabs(ey); }
			double ew = fabs(r[0] - l[0]) + fabs(t[0] - b[0]);
			double e = fmax(fabs(o[1] - ex), fmax(fabs(o[2] - ey), fabs(o[3] - ew)));
			double scale = fmax(1.0, fmax(fabs(ex), fabs(ey)));
			if (!isfinite(o[1]) || !isfinite(o[2])) e = INFINITY;
			/* the two triangles of the tilted quad are different planes:
			 * the neighbour across their shared diagonal is not this
			 * pixel's plane (the hardware's helper lanes would be) */
			if (tc->persp == 1 && abs((x & ~1) + (y & ~1) - (W - 2)) <= 3) e = 0;
			if (e > worst) { worst = e; wx = x; wy = y; }
			if (e / scale > worst_rel) worst_rel = e / scale;
			if (e / scale > tc->tol) bad++;
		}
	printf("%-16s %s worst=%.4g (rel %.3g) at %d,%d bad=%d", tc->name, bad ? "FAIL" : "ok  ",
	       worst, worst_rel, wx, wy, bad);
	if (wx >= 0) {
		float *o = &px[(wy * W + wx) * 4];
		printf("  [f=%.4g dx=%.4g dy=%.4g fw=%.4g]", o[0], o[1], o[2], o[3]);
	}
	printf("\n");
	glDeleteProgram(prog);
	if (getenv("DUMP") && !strcmp(getenv("DUMP"), tc->name))
		for (int y = 0; y < W; y += 21)
			for (int x = 0; x < W; x += 9) {
				float *o = &px[(y * W + x) * 4];
				printf("  %2d,%2d f=%.5g dx=%.5g dy=%.5g | f(x^1)=%.5g f(y^1)=%.5g\n", x, y, o[0], o[1], o[2],
				       px[(y * W + (x ^ 1)) * 4], px[((y ^ 1) * W + x) * 4]);
			}
	return bad != 0;
}

int main(int argc, char **argv)
{
	EGLDisplay d = eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
	eglInitialize(d, 0, 0);
	eglBindAPI(EGL_OPENGL_ES_API);
	EGLint ca[] = { EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 1, EGL_NONE };
	EGLContext c = eglCreateContext(d, EGL_NO_CONFIG_KHR, EGL_NO_CONTEXT, ca);
	eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, c);
	if (!c) { printf("no GLES 3.1 context\n"); return 2; }
	printf("%s | %s\n", glGetString(GL_RENDERER), glGetString(GL_VERSION));
	const char *ext = (const char *)glGetString(GL_EXTENSIONS);
	printf("EXT_color_buffer_float %d, NV_shader_noperspective_interpolation %d\n",
	       !!strstr(ext, "GL_EXT_color_buffer_float"), !!strstr(ext, "GL_NV_shader_noperspective_interpolation"));

	GLuint rt, fb;
	glGenTextures(1, &rt);
	glBindTexture(GL_TEXTURE_2D, rt);
	glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA32F, W, W);
	glGenFramebuffers(1, &fb);
	glBindFramebuffer(GL_FRAMEBUFFER, fb);
	glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, rt, 0);
	if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE)
		{ printf("RGBA32F framebuffer incomplete\n"); return 2; }
	glViewport(0, 0, W, W);

	/* A smooth 128x128 texture: r = x, g = y gradient with a ripple */
	GLuint tex;
	static float tp[128 * 128 * 4];
	for (int y = 0; y < 128; y++)
		for (int x = 0; x < 128; x++) {
			float *e = &tp[(y * 128 + x) * 4];
			e[0] = x / 128.0f; e[1] = 0.5f + 0.5f * sinf(x * 0.1f); e[2] = y / 128.0f; e[3] = 1;
		}
	glActiveTexture(GL_TEXTURE0);
	glGenTextures(1, &tex);
	glBindTexture(GL_TEXTURE_2D, tex);
	glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA32F, 128, 128);
	glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 128, 128, GL_RGBA, GL_FLOAT, tp);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);

	int fails = 0;
	for (int i = 0; i < NCASES; i++)
		if (argc < 2 || !strcmp(argv[1], cases[i].name))
			fails += run(&cases[i]);
	printf("%d of %d cases failed\n", fails, NCASES);
	return fails != 0;
}
