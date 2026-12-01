# Cyber Sled (Namco System 21) on the SHARED System 21 host (host.cmake, cybsled/src): this game adds its table
# (src/host/cs21_game.c), its two lifted 68000 programs (gen/cm_lifted.c, gen/cs_lifted.c), its controls and Debug page, and the
# coverage its DSP / 6809 / C68 programs are translated from at build time (tools/gen). cmake -S cybsled -B cybsled/build
cmake_minimum_required(VERSION 3.16)
project(cybsled C)
if(EXISTS ${CMAKE_CURRENT_LIST_DIR}/src/snd/s21_ym.cpp AND NOT WIN32)   # DEV only: the ymfm oracle (src/snd, opm_gate / S21_OPM_ORACLE); the game is all C
  enable_language(CXX)
endif()
set(S21_GAME_DIR ${CMAKE_CURRENT_LIST_DIR})
set(S21_EXE cs21)
set(S21_LIFT_M cm)                                     # gen/cm_lifted.c: the master 68000
set(S21_LIFT_S cs)                                     # gen/cs_lifted.c: the slave 68000
set(S21_GEN_PFX cs)
set(S21_DSP_GAME cs)                                   # tools/gen/c25_translate.py --game cs: the programs in the data ROM
set(S21_DSP_BLOCKS 0 1E16)
set(S21_DSP_SRC_ROMS cy1-data-u.3a cy1-data-l.1a)
set(S21_6809_GAME cs)
set(S21_SND_ROM cy1-snd0.8j)
set(S21_GAME_TABLE ${CMAKE_CURRENT_LIST_DIR}/src/host/cs21_game.c ${CMAKE_CURRENT_LIST_DIR}/src/board/s21_debug.c)
set(S21_GAME_SRC ${CMAKE_CURRENT_LIST_DIR}/src/host/s21_input.c ${CMAKE_CURRENT_LIST_DIR}/src/host/s21_debug_page.c)
include(${CMAKE_CURRENT_LIST_DIR}/host.cmake)
