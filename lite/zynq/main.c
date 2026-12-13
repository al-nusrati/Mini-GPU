/*
 * ============================================================================
 *  File    : zynq/main.c   (Vitis bare-metal application, ARM Cortex-A9)
 *  Purpose : Drives the Mini GPU (gpu_axil.v in the PL) from the ARM.
 *
 *  Part 1 - MEASURE (runs once at start, results on the serial terminal):
 *    for each scene: PING -> full command list (RESET, CLEAR, LOAD x n, DRAW,
 *    READ) -> cycles, counters, CRC32 of the frame, upload / draw / readback
 *    times, and the SAME scene drawn in software on the ARM (time + CRC).
 *    Save the terminal text as log.txt and run:  python pc/zynq_log.py log.txt
 *
 *  Part 2 - DEMO (loops forever, picture on the HDMI monitor):
 *    the turning teapot from anim_teapot.h, then the room for a few seconds.
 *
 *  Files to add to the Vitis app (src/): main.c, scene_teapot.h,
 *  scene_room.h, anim_teapot.h   (all made by pc/make_scene.py, pc/make_anim.py)
 *  Serial terminal: the board's USB-UART, 115200 baud.
 * ============================================================================
 */
#include <stdio.h>
#include <stdint.h>
#include "xil_io.h"
#include "xparameters.h"
#include "scene_teapot.h"
#include "scene_room.h"
#include "anim_teapot.h"

/* Base address from Vivado's Address Editor. Vitis normally defines it in
 * xparameters.h; the macro name depends on the block-design instance name.
 * If the GPU is not found, put the address shown in the Address Editor here. */
#if defined(XPAR_GPU_AXIL_0_BASEADDR)
#define GPU_BASE XPAR_GPU_AXIL_0_BASEADDR
#else
#define GPU_BASE 0x43C00000u
#endif

#define REG_TX     0x00
#define REG_STATUS 0x04
#define REG_RX     0x08
#define REG_ID     0x0C
#define ST_READY   0x01u
#define ST_DROPPED 0x10u

/* Timing: the Cortex-A9 global timer (in the PS), read directly, so no
 * timer library is needed (Vitis 2024.1 SDT has no xtime_l.h).
 * It counts at CPU clock / 2 = 333.33 MHz for the 666.67 MHz CPU set in Vivado. */
#define GT_BASE           0xF8F00200u
#define COUNTS_PER_SECOND 333333333ull
typedef uint64_t XTime;
static void timer_start(void) { Xil_Out32(GT_BASE + 0x08, Xil_In32(GT_BASE + 0x08) | 1u); }
static void XTime_GetTime(XTime* t)
{
    uint32_t hi, lo;
    do { hi = Xil_In32(GT_BASE + 0x04); lo = Xil_In32(GT_BASE + 0x00); }
    while (hi != Xil_In32(GT_BASE + 0x04));
    *t = ((uint64_t)hi << 32) | lo;
}

#define W 320
#define H 240
#define DEMO_TURNS     3          /* teapot turns per demo loop             */
#define ROOM_SECONDS   4          /* room shown for this long               */
#ifndef DEMO_LOOPS
#define DEMO_LOOPS     0          /* 0 = demo runs forever                  */
#endif

static uint16_t frame[W * H];

/* ---------------------------------------------------------------------------
 *  Byte link to the GPU (same protocol as the Basys3 UART)
 * ------------------------------------------------------------------------- */
static void gpu_put(uint8_t b)
{
    while ((Xil_In32(GPU_BASE + REG_STATUS) & ST_READY) == 0) { }
    Xil_Out32(GPU_BASE + REG_TX, b);
}

/* no ready check: only for LOAD_TRI payloads, where the GPU always accepts
 * one byte per clock (much faster than AXI writes). STATUS.dropped catches a miss. */
static void gpu_put_fast(uint8_t b) { Xil_Out32(GPU_BASE + REG_TX, b); }

static uint8_t gpu_get(void)
{
    uint32_t r;
    do { r = Xil_In32(GPU_BASE + REG_RX); } while ((r & 0x100u) == 0);
    return (uint8_t)r;
}

static uint32_t get32(void)
{
    uint32_t v = 0;
    for (int i = 0; i < 4; ++i) v |= (uint32_t)gpu_get() << (8 * i);
    return v;
}

static uint32_t crc32(const uint8_t* d, uint32_t n)
{
    uint32_t c = 0xFFFFFFFFu;
    for (uint32_t i = 0; i < n; ++i) {
        c ^= d[i];
        for (int k = 0; k < 8; ++k) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1u)));
    }
    return ~c;
}

static double us(XTime a, XTime b) { return (double)(b - a) * 1e6 / COUNTS_PER_SECOND; }
static int cmd_size(uint8_t op) { return op == 0x01 ? 3 : op == 0x02 ? 27 : 1; }

/* ---------------------------------------------------------------------------
 *  Software rasterizer on the ARM: the SAME algorithm as golden/golden.cpp.
 *  The fair CPU baseline: same chip, ARM Cortex-A9 vs our FPGA GPU.
 * ------------------------------------------------------------------------- */
typedef struct { int16_t x0, y0, x1, y1, x2, y2; int32_t z0, dzdx, dzdy; uint16_t color; } Tri;

static Tri      tris[2048];
static uint16_t sw_depth[W * H], sw_color[W * H];

static int16_t rd16(const uint8_t* p) { return (int16_t)(p[0] | (p[1] << 8)); }
static int32_t rd32(const uint8_t* p) { return (int32_t)((uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24)); }
static int not_top_left(int ax, int ay, int bx, int by) { int dx = bx - ax, dy = by - ay; return !((dy > 0) || (dy == 0 && dx < 0)); }

static void sw_raster(const Tri* t)
{
    int32_t a0 = t->y2 - t->y1, b0 = t->x1 - t->x2, a1 = t->y0 - t->y2, b1 = t->x2 - t->x0;
    int32_t a2 = t->y1 - t->y0, b2 = t->x0 - t->x1;
    int32_t area = (t->x2 - t->x0) * (t->y1 - t->y0) - (t->y2 - t->y0) * (t->x1 - t->x0);
    int minx = t->x0, maxx = t->x0, miny = t->y0, maxy = t->y0;
    if (t->x1 < minx) minx = t->x1;
    if (t->x2 < minx) minx = t->x2;
    if (t->x1 > maxx) maxx = t->x1;
    if (t->x2 > maxx) maxx = t->x2;
    if (t->y1 < miny) miny = t->y1;
    if (t->y2 < miny) miny = t->y2;
    if (t->y1 > maxy) maxy = t->y1;
    if (t->y2 > maxy) maxy = t->y2;
    if (minx < 0) minx = 0;
    if (maxx > W - 1) maxx = W - 1;
    if (miny < 0) miny = 0;
    if (maxy > H - 1) maxy = H - 1;
    if (area <= 0 || minx > maxx || miny > maxy) return;

    int32_t r0 = (minx - t->x1) * a0 + (miny - t->y1) * b0 - not_top_left(t->x1, t->y1, t->x2, t->y2);
    int32_t r1 = (minx - t->x2) * a1 + (miny - t->y2) * b1 - not_top_left(t->x2, t->y2, t->x0, t->y0);
    int32_t r2 = (minx - t->x0) * a2 + (miny - t->y0) * b2 - not_top_left(t->x0, t->y0, t->x1, t->y1);
    int64_t zr = (int64_t)t->z0 + (int64_t)t->dzdx * (minx - t->x0) + (int64_t)t->dzdy * (miny - t->y0);
    int addr_r = miny * W + minx;
    for (int y = miny; y <= maxy; ++y) {
        int32_t e0 = r0, e1 = r1, e2 = r2;  int64_t z = zr;  int addr = addr_r;
        for (int x = minx; x <= maxx; ++x) {
            if (e0 >= 0 && e1 >= 0 && e2 >= 0) {
                int64_t d = z >> 16;
                uint16_t dd = d < 0 ? 0 : d > 65535 ? 0xFFFF : (uint16_t)d;
                if (dd < sw_depth[addr]) { sw_depth[addr] = dd; sw_color[addr] = t->color; }
            }
            e0 += a0;  e1 += a1;  e2 += a2;  z += t->dzdx;  addr++;
        }
        r0 += b0;  r1 += b1;  r2 += b2;  zr += t->dzdy;  addr_r += W;
    }
}

/* ---------------------------------------------------------------------------
 *  Part 1: one full measured run of a scene
 * ------------------------------------------------------------------------- */
static void measure(const char* name, const uint8_t* scene, uint32_t len)
{
    XTime t0, t1, tUp0 = 0, tUp1 = 0;
    double upload_us = 0, draw_us = 0, read_us = 0;
    uint32_t cycles = 0, tested = 0, inside = 0, written = 0;

    for (uint32_t i = 0; i < len; ) {
        uint8_t op = scene[i];
        int n = cmd_size(op);
        if (op == 0x02 && tUp0 == 0) XTime_GetTime(&tUp0);
        if (op != 0x02 && tUp0 != 0 && tUp1 == 0) { XTime_GetTime(&tUp1); upload_us = us(tUp0, tUp1); }

        XTime_GetTime(&t0);
        for (int k = 0; k < n; ++k) gpu_put(scene[i + k]);
        if (op == 0x01 || op == 0x05) {
            if (gpu_get() != 0xA0) printf("bad ACK\r\n");
        } else if (op == 0x03) {
            if (gpu_get() != 0xD0) printf("bad DRAW reply\r\n");
            cycles = get32();  tested = get32();  inside = get32();  written = get32();
            XTime_GetTime(&t1);  draw_us = us(t0, t1);
        } else if (op == 0x04) {
            for (int p = 0; p < W * H; ++p) {
                uint16_t lo = gpu_get();
                frame[p] = (uint16_t)(lo | ((uint16_t)gpu_get() << 8));
            }
            XTime_GetTime(&t1);  read_us = us(t0, t1);
        }
        i += n;
    }

    /* same scene on the ARM */
    int ntri = 0;
    uint16_t clear_color = 0;
    for (uint32_t j = 0; j < len; j += cmd_size(scene[j])) {
        const uint8_t* p = &scene[j + 1];
        if (scene[j] == 0x01) clear_color = (uint16_t)rd16(p);
        if (scene[j] == 0x02 && ntri < 2048) {
            Tri* t = &tris[ntri++];
            t->x0 = rd16(p); t->y0 = rd16(p + 2); t->x1 = rd16(p + 4); t->y1 = rd16(p + 6);
            t->x2 = rd16(p + 8); t->y2 = rd16(p + 10);
            t->z0 = rd32(p + 12); t->dzdx = rd32(p + 16); t->dzdy = rd32(p + 20);
            t->color = (uint16_t)rd16(p + 24);
        }
    }
    const int RUNS = 10;
    double arm_total = 0;
    for (int r = 0; r < RUNS; ++r) {
        for (int q = 0; q < W * H; ++q) { sw_depth[q] = 0xFFFF; sw_color[q] = clear_color; }
        XTime_GetTime(&t0);
        for (int k = 0; k < ntri; ++k) sw_raster(&tris[k]);
        XTime_GetTime(&t1);
        arm_total += us(t0, t1);
    }
    double arm_us = arm_total / RUNS, fpga_us = cycles / 100.0;

    printf("SCENE %s\r\n", name);
    printf("triangles = %d\r\n", ntri);
    printf("cycles = %lu\r\n", (unsigned long)cycles);
    printf("tested = %lu\r\ninside = %lu\r\nwritten = %lu\r\n",
           (unsigned long)tested, (unsigned long)inside, (unsigned long)written);
    printf("crc32 = %08lx\r\n", (unsigned long)crc32((const uint8_t*)frame, sizeof(frame)));
    printf("arm_crc32 = %08lx\r\n", (unsigned long)crc32((const uint8_t*)sw_color, sizeof(sw_color)));
    printf("fpga_draw_us = %.1f\r\n", fpga_us);
    printf("arm_sw_us = %.1f\r\n", arm_us);
    printf("speedup = %.2f\r\n", arm_us / fpga_us);
    printf("upload_us = %.1f\r\ndraw_roundtrip_us = %.1f\r\nreadback_us = %.1f\r\n",
           upload_us, draw_us, read_us);
    printf("END\r\n");
}

/* ---------------------------------------------------------------------------
 *  Part 2: demo helpers (no READ: the HDMI output shows the picture)
 * ------------------------------------------------------------------------- */
static uint32_t show_frame(const uint8_t* payload, int ntri, uint16_t clear)
{
    gpu_put(0x05);                                  /* RESET_TRIS */
    gpu_get();
    for (int t = 0; t < ntri; ++t) {                /* LOAD_TRI x n */
        gpu_put_fast(0x02);
        for (int k = 0; k < 26; ++k) gpu_put_fast(payload[26 * t + k]);
    }
    gpu_put(0x01); gpu_put(clear & 0xFF); gpu_put(clear >> 8);   /* CLEAR after upload */
    gpu_get();
    gpu_put(0x03);                                  /* DRAW */
    gpu_get();
    uint32_t cycles = get32();
    get32(); get32(); get32();
    return cycles;
}

static void show_scene(const uint8_t* scene, uint32_t len)
{
    for (uint32_t i = 0; i < len; ) {                /* everything except READ */
        uint8_t op = scene[i];
        int n = cmd_size(op);
        if (op != 0x04) {
            for (int k = 0; k < n; ++k) gpu_put(scene[i + k]);
            if (op == 0x01 || op == 0x05) gpu_get();
            if (op == 0x03) { gpu_get(); get32(); get32(); get32(); get32(); }
        }
        i += n;
    }
}

static void wait_s(double s)
{
    XTime a, b;
    XTime_GetTime(&a);
    do { XTime_GetTime(&b); } while (us(a, b) < s * 1e6);
}

/* ===========================================================================
 *  main
 * ======================================================================== */
int main(void)
{
    timer_start();
    printf("\r\n=== Mini GPU on Zynq (AX7Z020) ===\r\n");
    uint32_t id = Xil_In32(GPU_BASE + REG_ID);
    printf("ID = %08lx (expect 47505503)\r\n", (unsigned long)id);
    if (id != 0x47505503u) { printf("GPU not found: check GPU_BASE / bitstream\r\n"); return 1; }

    gpu_put(0x00);                                  /* PING -> 'G' 'P' 'U' 0x3N */
    uint8_t g = gpu_get(), p = gpu_get(), u = gpu_get(), v = gpu_get();
    printf("PING = %c%c%c version %d lanes = %d\r\n", g, p, u, v >> 4, v & 0xF);

    /* ---- Part 1: measurements ---- */
    measure("teapot", SCENE_TEAPOT, SCENE_TEAPOT_LEN);
    measure("room",   SCENE_ROOM,   SCENE_ROOM_LEN);
    if (Xil_In32(GPU_BASE + REG_STATUS) & ST_DROPPED) printf("WARNING: a TX byte was dropped\r\n");

    /* ---- Part 2: demo loop on the HDMI monitor ---- */
    printf("DEMO: turning teapot + room on HDMI (Ctrl+C in the terminal does not stop it; reset the board)\r\n");
    for (int loop = 0; DEMO_LOOPS == 0 || loop < DEMO_LOOPS; ++loop) {
        XTime a, b;
        XTime_GetTime(&a);
        uint32_t last = 0;
        for (int turn = 0; turn < DEMO_TURNS; ++turn)
            for (int f = 0; f < ANIM_TEAPOT_FRAMES; ++f)
                last = show_frame(&ANIM_TEAPOT_DATA[ANIM_TEAPOT_OFS[f]], ANIM_TEAPOT_NTRI[f], ANIM_TEAPOT_CLEAR);
        XTime_GetTime(&b);
        double fps = DEMO_TURNS * ANIM_TEAPOT_FRAMES / (us(a, b) / 1e6);
        printf("teapot: %.1f frames/s (upload + draw), last draw %lu cycles%s\r\n", fps, (unsigned long)last,
               (Xil_In32(GPU_BASE + REG_STATUS) & ST_DROPPED) ? "  [DROPPED BYTES!]" : "");
        show_scene(SCENE_ROOM, SCENE_ROOM_LEN);
        wait_s(ROOM_SECONDS);
    }
    return 0;
}
