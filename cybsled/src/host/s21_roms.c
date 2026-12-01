/*
 * s21_roms.c -- the first run: a System 21 game's ROMs straight out of MAME's zips (the shared engine/romzip.c, as every game does).
 *
 * The set is the game's table (s21_game.h): its zips -- the game's own (cybsled.zip, aircomb.zip), namcoc67.zip (c67.bin, the C67 DSP's
 * internal ROM) and namcoc68.zip (c68.bin, the C68 I/O MCU's internal ROM); a MAME set that carries the two BIOS files inside the
 * game's zip works too -- and every chip by name and size. Each is checked against the zip's own CRC and written into the ROM folder
 * (extracted/). The zips are looked for in the current folder, roms/, the program's folder and its roms/. The clone sets' files in
 * sub-folders of the zip are not used. <game>/tools/setup_roms.py stays the developer's way (it also checks every chip against MAME's
 * CRC32 and builds the program images Ghidra reads; the game needs neither).
 */
#include <stdio.h>
#include <string.h>
#include <SDL2/SDL.h>
#include "romzip.h"
#include "s21_host.h"
#include "s21_game.h"

const char *s21_rom_setup(const char *romdir, int window)
{
    const s21_game_t *G = &s21_game;
    if (eng_romzip_missing(romdir, G->roms, G->nroms) && !strcmp(romdir, "extracted") && !eng_romzip_missing("roms", G->roms, G->nroms))
        return "roms";                                   /* chips unzipped loose into roms/ work too */
    if (!eng_romzip_missing(romdir, G->roms, G->nroms)) return romdir;
    char err[512], *base = SDL_GetBasePath();
    const bool ok = eng_romzip_autosetup(romdir, base, G->zips, 3, G->roms, G->nroms, err, sizeof err);
    SDL_free(base);
    if (ok) return romdir;
    fprintf(stderr, "%s needs its ROMs: %s\n", G->title, err);
    if (window) {
        char msg[1024];
        snprintf(msg, sizeof msg, "%s needs its ROMs.\n\nPut %s, %s and %s (the MAME ROM sets) in the \"roms\" folder next to this "
                 "program, then start it again.\n\n(%s)", G->title, G->zips[0], G->zips[1], G->zips[2], err);
        SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, G->title, msg, NULL);
    }
    return NULL;
}
