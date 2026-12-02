/*
 * ac21_game.c -- Air Combat's table for the shared System 21 host (../cybsled/src/board/s21_game.h): MAME's aircomb (AC2, US), its
 * chips, the C67 key check (MAME NAMCOS21_AIRCOMBAT), and what the host offers it -- no widescreen hooks (they are Cyber Sled's
 * programs' addresses) and no link play (MAME: "There's code for a SCI, is it even possible to play multiplayer?").
 */
#include <stdint.h>
#include "s21_game.h"
#include "s21_debug.h"

static const eng_rom_t ac_roms[] = {          /* MAME -listxml aircomb / namcoc67 / namcoc68 (CRCs: tools/setup_roms.py) */
    { "ac2-mpr-u.3j", 0x80000 },   { "ac2-mpr-l.1j", 0x80000 },      /* master 68000 (and the two C67 programs) */
    { "ac2-spr-u.6c", 0x20000 },   { "ac2-spr-l.4c", 0x20000 },      /* slave 68000 */
    { "ac1-snd0.8j", 0x20000 },                                       /* 6809 sound CPU */
    { "ac2-obj0.5s", 0x80000 },    { "ac2-obj1.5x", 0x80000 },    { "ac2-obj2.3s", 0x80000 },    { "ac2-obj3.3x", 0x80000 },
    { "ac2-obj4.4s", 0x80000 },    { "ac2-obj5.4x", 0x80000 },    { "ac2-obj6.2s", 0x80000 },    { "ac2-obj7.2x", 0x80000 },   /* C355 sprites */
    { "ac1-data-u.3a", 0x80000 },  { "ac1-data-l.1a", 0x80000 },     /* the shared data ROM */
    { "ac1-edata1-u.3c", 0x80000 },{ "ac1-edata1-l.1c", 0x80000 },   /* the extra data ROM */
    { "ac1-poi-h.2f", 0x80000 },   { "ac1-poi-lu.2k", 0x80000 },   { "ac1-poi-ll.2n", 0x80000 },     /* point ROM (one bank) */
    { "ac1-voi0.12b", 0x80000 },   { "ac1-voi1.12c", 0x80000 },   { "ac1-voi2.12d", 0x80000 },   { "ac1-voi3.12e", 0x80000 },  /* C140 samples */
    { "aircomb.nv", 0x2000 },                                         /* MAME's default NVRAM: the settings and calibration */
    { "c67.bin", 0x2000 },                                            /* namcoc67.zip */
    { "c68.bin", 0x8000 },                                            /* namcoc68.zip */
};

const s21_game_t s21_game = {
    .title = "Air Combat", .tag = "AC21", .shot_prefix = "ac21", .cfg_file = "ac21_controls.cfg", .nv_file = "ac21.nv",
    .log_file = "aircomb.log", .log_tag = "[ac21]",
    .mpr = { "ac2-mpr-u.3j", "ac2-mpr-l.1j" },
    .spr = { "ac2-spr-u.6c", "ac2-spr-l.4c" }, .spr_bytes = 0x20000,     /* 256 KB; MAME's 512 KB region is zero above */
    .data = { "ac1-data-u.3a", "ac1-data-l.1a" }, .edata = { "ac1-edata1-u.3c", "ac1-edata1-l.1c" },
    .snd = "ac1-snd0.8j",
    .voi = { "ac1-voi0.12b", "ac1-voi1.12c", "ac1-voi2.12d", "ac1-voi3.12e" },
    .obj = { "ac2-obj0.5s", "ac2-obj1.5x", "ac2-obj2.3s", "ac2-obj3.3x", "ac2-obj4.4s", "ac2-obj5.4x", "ac2-obj6.2s", "ac2-obj7.2x" },
    .poi = { { "ac1-poi-h.2f", "ac1-poi-lu.2k", "ac1-poi-ll.2n" }, { NULL, NULL, NULL } },
    .default_nv = "aircomb.nv",
    .zips = { "aircomb.zip", "namcoc67.zip", "namcoc68.zip" },
    .roms = ac_roms, .nroms = (int)(sizeof ac_roms / sizeof ac_roms[0]),
    .cuskey_pc = { 0x8062, 0x806A, 0x8071 }, .cuskey_val = { 0xFEB9, 0xFFFF, 0x0146 },   /* MAME NAMCOS21_AIRCOMBAT */
    .snd_swap = false, .snd_c140_gain = 0.50, .snd_ym_gain = 0.30,
    .widescreen = true, .online = false,
    .wide_dsp_addr = 0x8415, .wide_dsp_pc = 0x861F,   /* the master copies the slave's scene header (RPTK 0x19 ; BLKD 0x20C,*+ to DSP RAM 0x8400) */
    .fps_default = 60,                         /* Auto's 120 Hz re-show missed refreshes at this game's frame cost (engine/eng_display.h) */
};

/* Cyber Sled's developer test mode (src/board/s21_debug.c) is its own: here every hook says "not this one" */
struct s21_inputs;
int s21_dbg_sub(int cpu, uint32_t entry, uint32_t *alt) { (void)cpu; (void)entry; (void)alt; return 0; }
void s21_debug_frame(struct s21_inputs *in) { (void)in; }
void s21_debug_enable(int on) { (void)on; }
int s21_debug_enabled(void) { return 0; }
int s21_debug_dev_entered(void) { return 0; }
