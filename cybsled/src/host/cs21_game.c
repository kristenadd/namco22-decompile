/*
 * cs21_game.c -- Cyber Sled's table for the shared System 21 host (s21_game.h): MAME's cybsled (World, CY2), its chips, the C67 key
 * check, and what the host offers it (Hor+ widescreen, the C139 link and online play, the developer test mode's Debug page).
 */
#include "s21_game.h"

static const eng_rom_t cs_roms[] = {          /* MAME -listxml cybsled / namcoc67 / namcoc68 (CRCs: docs/ROM_CHECKSUMS.md) */
    { "cy2-mpr-u.3j", 0x80000 },   { "cy2-mpr-l.1j", 0x80000 },      /* master 68000 */
    { "cy2-spr-u.6c", 0x80000 },   { "cy2-spr-l.4c", 0x80000 },      /* slave 68000 */
    { "cy1-snd0.8j", 0x20000 },                                       /* 6809 sound CPU */
    { "cy1-obj0.5s", 0x80000 },    { "cy1-obj1.5x", 0x80000 },    { "cy1-obj2.3s", 0x80000 },    { "cy1-obj3.3x", 0x80000 },
    { "cy1-obj4.4s", 0x80000 },    { "cy1-obj5.4x", 0x80000 },    { "cy1-obj6.2s", 0x80000 },    { "cy1-obj7.2x", 0x80000 },   /* C355 sprites */
    { "cy1-data-u.3a", 0x80000 },  { "cy1-data-l.1a", 0x80000 },     /* the shared data ROM (incl. the DSP programs) */
    { "cy1-edata0-u.3b", 0x80000 },{ "cy1-edata0-l.1b", 0x80000 },   /* the extra data ROM */
    { "cy1-poi-h1.2f", 0x80000 },  { "cy1-poi-lu1.2k", 0x80000 },  { "cy1-poi-ll1.2n", 0x80000 },    /* point ROM */
    { "cy1-poi-h2.2j", 0x80000 },  { "cy1-poi-lu2.2l", 0x80000 },  { "cy1-poi-ll2.2p", 0x80000 },
    { "cy1-voi0.12b", 0x80000 },   { "cy1-voi1.12c", 0x80000 },   { "cy1-voi2.12d", 0x80000 },   { "cy1-voi3.12e", 0x80000 },  /* C140 samples */
    { "cybsled.nv", 0x2000 },                                         /* MAME's default NVRAM: the settings and calibration */
    { "c67.bin", 0x2000 },                                            /* namcoc67.zip */
    { "c68.bin", 0x8000 },                                            /* namcoc68.zip */
};

/* widescreen: the battle HUD's C355 sprite formats, which may move to the picture's edges (src/video/s21_video.c) */
static int cs_hud_fmt(int f)
{
    return (f >= 904 && f <= 905) || f == 921 || (f >= 923 && f <= 926) || (f >= 930 && f <= 934) || f == 937 || f == 939
        || (f >= 943 && f <= 946) || (f >= 951 && f <= 953) || f == 955 || f == 957 || f == 958 || f == 962 || f == 963
        || (f >= 986 && f <= 989) || (f >= 994 && f <= 997) || f == 1002 || f == 1107 || f == 1108 || f == 884;
}

const s21_game_t s21_game = {
    .title = "Cyber Sled", .tag = "CS", .shot_prefix = "cs", .cfg_file = "cs21_controls.cfg", .nv_file = "cs21.nv",
    .log_file = "cybsled.log", .log_tag = "[cs21]",
    .mpr = { "cy2-mpr-u.3j", "cy2-mpr-l.1j" },
    .spr = { "cy2-spr-u.6c", "cy2-spr-l.4c" }, .spr_bytes = 0x40000,     /* MAME maps 512 KB of the 1 MB pair */
    .data = { "cy1-data-u.3a", "cy1-data-l.1a" }, .edata = { "cy1-edata0-u.3b", "cy1-edata0-l.1b" },
    .snd = "cy1-snd0.8j",
    .voi = { "cy1-voi0.12b", "cy1-voi1.12c", "cy1-voi2.12d", "cy1-voi3.12e" },
    .obj = { "cy1-obj0.5s", "cy1-obj1.5x", "cy1-obj2.3s", "cy1-obj3.3x", "cy1-obj4.4s", "cy1-obj5.4x", "cy1-obj6.2s", "cy1-obj7.2x" },
    .poi = { { "cy1-poi-h1.2f", "cy1-poi-lu1.2k", "cy1-poi-ll1.2n" }, { "cy1-poi-h2.2j", "cy1-poi-lu2.2l", "cy1-poi-ll2.2p" } },
    .default_nv = "cybsled.nv",
    .zips = { "cybsled.zip", "namcoc67.zip", "namcoc68.zip" },
    .roms = cs_roms, .nroms = (int)(sizeof cs_roms / sizeof cs_roms[0]),
    .cuskey_pc = { 0x8061, 0x8069, 0x8070 }, .cuskey_val = { 0xFE95, 0xFFFF, 0x016A },   /* MAME NAMCOS21_CYBERSLED */
    .snd_swap = true, .snd_c140_gain = 0.25, .snd_ym_gain = 0.15,
    .widescreen = true, .online = true,
    .wide_dsp_addr = 0x8415, .wide_dsp_pc = 0x85BF, .wide_hud_fmt = cs_hud_fmt,        /* the Debug page: s21_extra_page() in src/host/s21_debug_page.c */
};
