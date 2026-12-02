/*
 * s21_game.h -- what makes a System 21 (C67) game more than the board: the SHARED host in cybsled/src runs any of them, and each game
 * adds only this table (Cyber Sled: src/host/cs21_game.c; Air Combat: ../aircomb/src/ac21_game.c), its two lifted 68000 programs, its
 * translated DSP / 6809 / C68 programs (generated at build time from its ROMs and its coverage, cybsled/host.cmake) and its controls
 * (the s21_input_* functions of src/host/s21_host.h). The board, the DSPs, the sound board, the C68, the picture and the window are
 * the same code for every game -- the differences MAME's namcos21_c67.cpp draws between them are the fields below.
 */
#ifndef S21_GAME_H
#define S21_GAME_H
#include <stdint.h>
#include <stdbool.h>
#include "romzip.h"                    /* eng_rom_t */

typedef struct {
    const char *title;                 /* "Cyber Sled": the window, messages */
    const char *tag;                   /* "CS": the host's test variables (engine/ss22_host.c) */
    const char *shot_prefix;           /* screenshots/<prefix>_<date>.ppm */
    const char *cfg_file;              /* the settings file beside the program */
    const char *nv_file;               /* the NVRAM (settings, calibration, high scores) beside the program */
    const char *log_file;              /* Windows: the log beside the .exe */
    const char *log_tag;               /* "[cs21]": the host's own messages */
    /* the chips (MAME's names). ROM_LOAD16_BYTE pairs: [0] the 'u' chip = the even byte */
    const char *mpr[2];                /* master 68000, 512 KB each */
    const char *spr[2]; uint32_t spr_bytes;   /* slave 68000: each chip's size (Cyber Sled 512 KB, Air Combat 128 KB) */
    const char *data[2], *edata[2];    /* the data ROM and the extra data ROM, 512 KB each */
    const char *snd;                   /* the 6809's 128 KB */
    const char *voi[4];                /* the C140's four 512 KB sample chips */
    const char *obj[8];                /* the C355's sprite chips, ROM_LOAD32_BYTE */
    const char *poi[2][3];             /* the point ROM: two banks of three 512 KB chips (h, lu, ll); a NULL bank is zeroes */
    const char *default_nv;            /* MAME's default NVRAM ("nvram" region: settings incl. calibration) */
    /* first run: MAME's zips and every chip the game needs (src/host/s21_roms.c, engine/romzip.c) */
    const char *zips[3];
    const eng_rom_t *roms; int nroms;
    /* the master C67's key check (MAME namcos21_dsp_c67 dspcuskey_r): the value at each PC after the fetch */
    uint16_t cuskey_pc[3], cuskey_val[3];
    /* the speakers (MAME): Cyber Sled's two are front / rear with its routes swapped, C140 0.25, YM2151 0.15 */
    bool snd_swap; double snd_c140_gain, snd_ym_gain;
    /* what the host offers */
    bool widescreen;                   /* Hor+ widescreen offered (Display > Widescreen) */
    /* widescreen, the game's own hooks (0 / NULL = none): the master C67's write of the slave's reject-window half-size (DSP RAM
     * address and the PC of the writing instruction, src/dsp/s21_dsp.c), and which C355 sprite formats are HUD that may move to
     * the picture's edges (src/video/s21_video.c) */
    uint16_t wide_dsp_addr, wide_dsp_pc;
    int (*wide_hud_fmt)(int fmt);
    bool online;                       /* the C139 link to another cabinet and the Online page (src/link) */
    int fps_default;                   /* Display > Frame rate with nothing saved: 0 = Auto (the display's rate), 60 = one picture a frame */
} s21_game_t;

extern const s21_game_t s21_game;      /* defined by the game's table */
#endif
