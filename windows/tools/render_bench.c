/*
 * MiniClock renderer microbenchmark.
 *
 * Compile with:
 *   zig cc -target x86_64-windows-gnu -std=c11 -Os -s render_bench.c -lgdi32
 *
 * Includes render.h directly (no main.c). Uses only the preserved renderer API:
 *   static Surface frame;
 *   static void cleanup(void);
 *   static BOOL rebuild(int size, int scale, BOOL seconds, BOOL bold);
 *   static BOOL render(SYSTEMTIME t, BOOL seconds);
 * plus frame.w / frame.h / frame.pixels for frame checksums.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include "../src/render.h"

static double now_ms(void) {
    LARGE_INTEGER f, c;
    QueryPerformanceFrequency(&f);
    QueryPerformanceCounter(&c);
    return (double)c.QuadPart * 1000.0 / (double)f.QuadPart;
}

/* Canonical FNV-1a 32-bit over the frame's DWORD pixel buffer (raw bytes). */
static unsigned fnv1a_pixels(const Surface *s) {
    const unsigned char *p = (const unsigned char *)s->pixels;
    size_t n = (size_t)s->w * (size_t)s->h * sizeof(DWORD);
    unsigned h = 2166136261u;
    while (n--) {
        h ^= *p++;
        h *= 16777619u;
    }
    return h;
}

int main(void) {
    SYSTEMTIME t = {0};
    t.wHour = 12;
    t.wMinute = 34;
    t.wSecond = 56;

    /* --- rebuild hidden (100 iterations, rebuild + cleanup) --- */
    {
        double t0 = now_ms();
        for (int i = 0; i < 100; i++) {
            if (!rebuild(1, 96, 0, 0)) {
                printf("ERROR: rebuild(1, 96, seconds=0, bold=0) failed at iteration %d\n", i);
                cleanup();
                return 1;
            }
            cleanup();
        }
        double t1 = now_ms();
        printf("rebuild hidden avg: %.3f ms (%d iterations)\n", (t1 - t0) / 100.0, 100);
    }

    /* --- rebuild seconds (100 iterations, rebuild + cleanup) --- */
    {
        double t0 = now_ms();
        for (int i = 0; i < 100; i++) {
            if (!rebuild(1, 96, 1, 0)) {
                printf("ERROR: rebuild(1, 96, seconds=1, bold=0) failed at iteration %d\n", i);
                cleanup();
                return 1;
            }
            cleanup();
        }
        double t1 = now_ms();
        printf("rebuild seconds avg: %.3f ms (%d iterations)\n", (t1 - t0) / 100.0, 100);
    }

    /* --- render minute (N=2000, seconds hidden, minute changes each call) --- */
    {
        const int N = 2000;
        if (!rebuild(1, 96, 0, 0)) {
            printf("ERROR: rebuild(1, 96, seconds=0, bold=0) failed before render minute benchmark\n");
            cleanup();
            return 1;
        }
        t.wHour = 12; t.wMinute = 34; t.wSecond = 56;
        if (!render(t, 0)) {
            printf("ERROR: initial render(t, 0) failed before render minute benchmark\n");
            cleanup();
            return 1;
        }
        double t0 = now_ms();
        for (int i = 0; i < N; i++) {
            t.wMinute = (t.wMinute + 1) % 60;
            render(t, 0);
        }
        double t1 = now_ms();
        printf("render minute avg: %.4f ms (%d iterations)\n", (t1 - t0) / N, N);
    }

    /* --- render seconds-only (N=2000, seconds shown, second changes each call) --- */
    {
        const int N = 2000;
        if (!rebuild(1, 96, 1, 0)) {
            printf("ERROR: rebuild(1, 96, seconds=1, bold=0) failed before render seconds-only benchmark\n");
            cleanup();
            return 1;
        }
        t.wHour = 12; t.wMinute = 34; t.wSecond = 56;
        if (!render(t, 1)) {
            printf("ERROR: initial render(t, 1) failed before render seconds-only benchmark\n");
            cleanup();
            return 1;
        }
        double t0 = now_ms();
        for (int i = 0; i < N; i++) {
            t.wSecond = (t.wSecond + 1) % 60;
            if (t.wSecond == 0) t.wMinute = (t.wMinute + 1) % 60;
            render(t, 1);
        }
        double t1 = now_ms();
        printf("render seconds-only avg: %.4f ms (%d iterations)\n", (t1 - t0) / N, N);
    }

    /* --- deterministic frame checksums --- */
    {
        if (!rebuild(1, 96, 1, 0)) {
            printf("ERROR: rebuild(1, 96, seconds=1, bold=0) failed before seconds checksum\n");
            cleanup();
            return 1;
        }
        t.wHour = 12; t.wMinute = 34; t.wSecond = 56;
        if (!render(t, 1)) {
            printf("ERROR: render(12:34:56, seconds=1) failed before checksum\n");
            cleanup();
            return 1;
        }
        unsigned h = fnv1a_pixels(&frame);
        printf("checksum seconds-shown 12:34:56: %08X (frame %dx%d)\n", h, frame.w, frame.h);
        cleanup();

        if (!rebuild(1, 96, 0, 0)) {
            printf("ERROR: rebuild(1, 96, seconds=0, bold=0) failed before minute checksum\n");
            cleanup();
            return 1;
        }
        t.wHour = 12; t.wMinute = 35; t.wSecond = 0;
        if (!render(t, 0)) {
            printf("ERROR: render(12:35:00, seconds=0) failed before checksum\n");
            cleanup();
            return 1;
        }
        unsigned h2 = fnv1a_pixels(&frame);
        printf("checksum minute-change 12:35:00: %08X (frame %dx%d)\n", h2, frame.w, frame.h);
        cleanup();
    }

    return 0;
}
