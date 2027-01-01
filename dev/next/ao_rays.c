/* Casts the rays for bake_ao.py. Arguments: in, out, length of the volume, length of the car.
   in:  int n, then n triangles of 9 floats   (car axes: x back, y right, z up)
   out: NX*NY*NZ*6 bytes, how open the surroundings are for +x +y +z -x -y -z */
#include <float.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { NX = 128, NY = 64, NZ = 64, RAYS = 192, THREADS = 4 };
static const float MIN[3] = {-0.20f, -1.0f, 0.0f}; static float SIZE[3] = {4.40f, 2.0f, 2.0f}, tail;     /* tail: x of the rear bumper */
typedef struct { float lo[3], hi[3]; int a, n; } Node;      /* n > 0: leaf of n triangles from a, else children a and a+1 */
static float *T; static int *ID; static Node *B; static int used = 1, N;
static float dir[RAYS][3]; static unsigned char *out;

static float mid(int t, int k) { float *p = T + 9 * t; return p[k] + p[3 + k] + p[6 + k]; }
static int axis;
static int cmp(const void *a, const void *b) { float x = mid(*(int *)a, axis), y = mid(*(int *)b, axis); return (x > y) - (x < y); }

static void split(int b, int a, int n)
{
    Node *q = B + b; int k, i;
    for (k = 0; k < 3; k++) { q->lo[k] = FLT_MAX; q->hi[k] = -FLT_MAX; }
    for (i = a; i < a + n; i++) for (k = 0; k < 9; k++) {
        float v = T[9 * ID[i] + k]; if (v < q->lo[k % 3]) q->lo[k % 3] = v; if (v > q->hi[k % 3]) q->hi[k % 3] = v; }
    if (n <= 4) { q->a = a; q->n = n; return; }
    axis = 0; for (k = 1; k < 3; k++) if (q->hi[k] - q->lo[k] > q->hi[axis] - q->lo[axis]) axis = k;
    qsort(ID + a, n, sizeof(int), cmp);
    int c = used; used += 2; q->a = c; q->n = 0;
    split(c, a, n / 2); split(c + 1, a + n / 2, n - n / 2);
}

static int blocked(const float *o, const float *d)
{
    int st[64], s = 0; float inv[3] = {1 / d[0], 1 / d[1], 1 / d[2]}; st[s++] = 0;
    while (s) {
        Node *q = B + st[--s]; float t0 = 1e-4f, t1 = FLT_MAX; int k;
        for (k = 0; k < 3; k++) {
            float a = (q->lo[k] - o[k]) * inv[k], b = (q->hi[k] - o[k]) * inv[k];
            if (a > b) { float t = a; a = b; b = t; } if (a > t0) t0 = a; if (b < t1) t1 = b; }
        if (t0 > t1) continue;
        if (!q->n) { st[s++] = q->a; st[s++] = q->a + 1; continue; }
        for (k = q->a; k < q->a + q->n; k++) {
            float *p = T + 9 * ID[k], e[3], f[3], h[3], r[3], c[3]; int i;
            for (i = 0; i < 3; i++) { e[i] = p[3 + i] - p[i]; f[i] = p[6 + i] - p[i]; r[i] = o[i] - p[i]; }
            h[0] = d[1]*f[2] - d[2]*f[1]; h[1] = d[2]*f[0] - d[0]*f[2]; h[2] = d[0]*f[1] - d[1]*f[0];
            float det = e[0]*h[0] + e[1]*h[1] + e[2]*h[2]; if (fabsf(det) < 1e-12f) continue;
            float u = (r[0]*h[0] + r[1]*h[1] + r[2]*h[2]) / det; if (u < 0 || u > 1) continue;
            c[0] = r[1]*e[2] - r[2]*e[1]; c[1] = r[2]*e[0] - r[0]*e[2]; c[2] = r[0]*e[1] - r[1]*e[0];
            float v = (d[0]*c[0] + d[1]*c[1] + d[2]*c[2]) / det; if (v < 0 || u + v > 1) continue;
            if ((f[0]*c[0] + f[1]*c[1] + f[2]*c[2]) / det > 1e-4f) return 1;
        }
    }
    return 0;
}

static void *work(void *arg)
{
    for (int ix = (int)(long)arg; ix < NX; ix += THREADS) for (int iz = 0; iz < NZ; iz++) for (int iy = 0; iy < NY; iy++) {
        float o[3] = {MIN[0] + SIZE[0] * (ix + .5f) / NX, MIN[1] + SIZE[1] * (iy + .5f) / NY, MIN[2] + SIZE[2] * (iz + .5f) / NZ};
        float open[6] = {0}, all[6] = {0};
        for (int r = 0; r < RAYS; r++) {
            const float *d = dir[r]; float see = 0;
            if (!blocked(o, d)) {
                see = 1;
                if (d[2] < 0) {       /* the ground is dark below the car and brightens around it */
                    float t = -o[2] / d[2], x = o[0] + t * d[0], y = o[1] + t * d[1];
                    float ex = fmaxf(fabsf(x - tail / 2) - tail / 2, 0), ey = fmaxf(fabsf(y) - 0.80f, 0), e = sqrtf(ex * ex + ey * ey);
                    see = 0.15f + 0.85f * fminf(e / 0.8f, 1);
                }
            }
            for (int k = 0; k < 3; k++) { int a = d[k] > 0 ? k : k + 3; open[a] += fabsf(d[k]) * see; all[a] += fabsf(d[k]); }
        }
        unsigned char *p = out + 6 * ((ix * NZ + iz) * NY + iy);
        for (int k = 0; k < 6; k++) p[k] = (unsigned char)(255 * open[k] / all[k] + .5f);
    }
    return 0;
}

int main(int argc, char **argv)
{
    FILE *f = fopen(argv[1], "rb"); if (argc < 5 || !f || fread(&N, 4, 1, f) != 1) return 1;
    SIZE[0] = atof(argv[3]); tail = atof(argv[4]);
    T = malloc(36L * N); ID = malloc(4L * N); B = malloc(sizeof(Node) * (2L * N + 1)); out = malloc(6L * NX * NY * NZ);
    if (fread(T, 36, N, f) != (size_t)N) return 1; fclose(f);
    for (int i = 0; i < N; i++) ID[i] = i;
    split(0, 0, N);
    for (int i = 0; i < RAYS; i++) { float z = 1 - 2 * (i + .5f) / RAYS, r = sqrtf(1 - z * z), a = 2.3999632f * i; dir[i][0] = r * cosf(a) + 1e-7f; dir[i][1] = r * sinf(a) + 1e-7f; dir[i][2] = z; }
    pthread_t t[THREADS]; for (long i = 0; i < THREADS; i++) pthread_create(t + i, 0, work, (void *)i);
    for (int i = 0; i < THREADS; i++) pthread_join(t[i], 0);
    f = fopen(argv[2], "wb"); fwrite(out, 1, 6L * NX * NY * NZ, f); fclose(f); return 0;
}
