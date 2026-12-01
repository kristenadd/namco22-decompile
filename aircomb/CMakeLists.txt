# Air Combat (Namco System 21, MAME aircomb) on the SHARED System 21 host (../cybsled/host.cmake, ../cybsled/src): this folder adds
# only the game's table (src/ac21_game.c), its controls (src/ac21_input.c), its two lifted 68000 programs (gen/acm_lifted.c master,
# gen/acs_lifted.c slave: tools/lift.sh) and the coverage its C67 / 6809 / C68 programs are translated from at build time
# (tools/gen, from MAME traces: tools/mame). cmake -S aircomb -B aircomb/build
cmake_minimum_required(VERSION 3.16)
project(aircomb C)
set(S21_GAME_DIR ${CMAKE_CURRENT_LIST_DIR})
set(S21_EXE ac21)
set(S21_LIFT_M acm)                                    # gen/acm_lifted.c: the master 68000
set(S21_LIFT_S acs)                                    # gen/acs_lifted.c: the slave 68000
set(S21_GEN_PFX ac)
set(S21_DSP_GAME ac21)                                 # tools/gen/c25_translate.py --game ac21: the programs in the master's ROM
set(S21_DSP_BLOCKS 38326 3A280)
set(S21_DSP_SRC_ROMS ac2-mpr-u.3j ac2-mpr-l.1j)
set(S21_6809_GAME ac21)
set(S21_SND_ROM ac1-snd0.8j)
set(S21_GAME_TABLE ${CMAKE_CURRENT_LIST_DIR}/src/ac21_game.c)
set(S21_GAME_SRC ${CMAKE_CURRENT_LIST_DIR}/src/ac21_input.c)
include(${CMAKE_CURRENT_LIST_DIR}/../cybsled/host.cmake)
