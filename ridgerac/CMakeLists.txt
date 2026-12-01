cmake_minimum_required(VERSION 3.16)
project(ridgerac C)
# Ridge Racer (System 22, MAME `ridgerac`, World RR2 Ver.B) on the SHARED runtime: ../raverace/src (the board, its devices, the host) + ../engine, with this game's
# own lifted 68K (gen/rr_lifted.c, the rr_* ABI: tools/lift/lift.py from Ghidra's p-code, seeded with MAME's coverage --
# tools/lift/seeds.txt, see tools/README.md) and one table (src/rc_game.c).  HARD RULE 3: no copies.
if(NOT CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
  message(FATAL_ERROR "gcc or clang required (the lifted code uses computed labels and statement expressions)")
endif()
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE RelWithDebInfo)
endif()
set(CMAKE_C_STANDARD 11)
set(CMAKE_C_EXTENSIONS ON)
add_compile_options(-fno-strict-aliasing -fwrapv)
set(RR ${CMAKE_CURRENT_SOURCE_DIR}/../raverace)
# PORTABLE (default ON): pin glibc symbol versions so a binary built here runs on older systems -- the Steam Deck included
option(PORTABLE "Bind glibc symbols to baseline versions (runs on glibc >= 2.34)" ON)
if(PORTABLE AND NOT WIN32 AND CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|AMD64")
  add_compile_options(-include ${RR}/include/glibc_compat.h)
endif()
include_directories(${RR}/include gen)
include(${CMAKE_CURRENT_SOURCE_DIR}/../engine/engine.cmake)
set_source_files_properties(gen/rr_lifted.c PROPERTIES COMPILE_OPTIONS "-O1;-w")
find_package(PkgConfig REQUIRED)
pkg_check_modules(SDL2 REQUIRED sdl2)
if(WIN32)
  set(ZLIB_USE_STATIC_LIBS ON)
endif()
find_package(ZLIB REQUIRED)
set(OpenGL_GL_PREFERENCE GLVND)
find_package(OpenGL REQUIRED)

# The master DSP programs -- the C71 BIOS + the game program the 68K uploads (count word at ROM 0x21A50, the same upload code as Ridge
# Racer 2's 0xCA632) + the seven MPU/DSP BOARD test programs (0x20414..0x20C7A: word for word Ridge Racer 2's 0x2B30A..0x2BB70, so
# their coverage is Ridge Racer 2's under the new addresses) -- TRANSLATED to C by the shared ../tools/gen/c25_translate.py from the
# ROM files and tools/gen/c25.cov (addresses + block, no ROM data: MAME traces, tools/mame/cov.py).
find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_custom_command(OUTPUT ${CMAKE_CURRENT_SOURCE_DIR}/gen/rr_c25.c
  COMMAND ${Python3_EXECUTABLE} ../tools/gen/c25_translate.py --game rr --roms extracted --main-rom ridgerac_main.bin --block 21A50
          --block 20414 --block 20474 --block 2056C --block 206AC --block 2092C --block 20C1C --block 20C7A
          --cov tools/gen/c25.cov --out gen/rr_c25.c --func rr_c25_exec
  WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
  DEPENDS ../tools/gen/c25_translate.py tools/gen/c25.cov ../engine/c25/c71_bios.inc
  COMMENT "translating Ridge Racer's master DSP program")
set_source_files_properties(gen/rr_c25.c PROPERTIES COMPILE_OPTIONS "-O2;-w")

# The sound program -- the C74 BIOS (c74.bin) + rr1data.6r, the BIOS copying the data ROM's code from offset 0x46 to MCU RAM 0xBE00
# (measured: every executed RAM instruction in MAME's traces decodes as MAME did only at that offset) -- TRANSLATED by Rave Racer's
# tools/gen/snd_translate.py from tools/gen/snd.cov (MAME traces, with the M/X flags tracked along them: tools/mame/cov.py).
# The 68K uploads no sound code: SND_UPLOAD=none.
add_custom_command(OUTPUT ${CMAKE_CURRENT_SOURCE_DIR}/gen/snd_driver.c
  COMMAND ${CMAKE_COMMAND} -E env SND_DATA=rr1data.6r SND_RAMCODE=BE00:C000:BDBA SND_UPLOAD=none
          ${Python3_EXECUTABLE} ${RR}/tools/gen/snd_translate.py tools/gen/snd.cov
  WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
  DEPENDS ${RR}/tools/gen/snd_translate.py ${RR}/tools/gen/m7700_decode.py ${RR}/tools/gen/snd_rom.py ${RR}/tools/gen/c74_bios.cov ../tools/gen/snd_spin.inc ../tools/gen/snd_dispatch.py ../tools/gen/snd_indirect.py ../tools/gen/snd_exits.py tools/gen/snd.cov
  COMMENT "translating Ridge Racer's sound program")
set_source_files_properties(gen/snd_driver.c PROPERTIES COMPILE_OPTIONS "-O1;-w")

# Windows (MinGW-w64): Rave Racer's block, as acedriver/CMakeLists.txt
if(WIN32)
  add_compile_options(-include ${RR}/include/win_compat.h)
  add_link_options(-mwindows -static-libgcc -static)
  set(SDL2_LIBRARIES ${SDL2_STATIC_LDFLAGS})
  set(RC_GL_LIB "")
  set(RC_GL_SRC ${NAMCO22_ENGINE_DIR}/gl_dyn.c)
  set(RC_NET_LIB ws2_32)
else()
  set(RC_GL_LIB OpenGL::GL)
  set(RC_GL_SRC "")
  set(RC_NET_LIB "")
endif()

set(RC_RD ${RR}/src/rd/rd_core.c src/rc_rd_stub.c)
set(RC_CORE ${RR}/src/rr_romzip.c ${NAMCO22_ENGINE_DIR}/romzip.c ${RR}/src/rr_main.c ${NAMCO22_ENGINE_LIFT_SRC}
    ${RR}/src/rr_mem.c ${RR}/src/rr_hw.c ${RR}/src/rr_env.c src/rc_game.c ${RR}/src/rr_link.c ${RR}/src/rr_net.c ${NAMCO22_ENGINE_NET_SRC} ${RR}/src/rr_dsp.c
    ${NAMCO22_ENGINE_C25_SRC} gen/rr_c25.c ${RR}/src/rr_scene.c ${RR}/src/rr_gl.c ${NAMCO22_ENGINE_GL_SRC}
    ${RR}/src/rr_host.c ${RR}/src/rr_ui.c ${RR}/src/rr_input.c ${NAMCO22_ENGINE_DIR}/twin_stick.c ${NAMCO22_ENGINE_FFB_SRC} ${RR}/src/rr_audio.c ${NAMCO22_ENGINE_SND_SRC}
    ${RR}/src/snd/snd_board.c gen/rr_lifted.c ${RC_RD})

# THE GAME: the lifted 68K, the translated master DSP and sound programs, the shared engine. No interpreter of any kind
# (HARD RULE 1/2: nm shows no c25_interp_exec, no m37710 fetch/decode).
add_executable(rc ${RR}/src/rr_win.c ${RC_CORE} ${RC_GL_SRC} gen/snd_driver.c)
if(APPLE)   # the menu drawn with the platform's own controls (packaging/apple/native_menu.m, from src/rr_ui.c's rows)
  target_sources(rc PRIVATE ${NAMCO22_NATIVE_MENU_SRC})
endif()
target_include_directories(rc PRIVATE ${SDL2_INCLUDE_DIRS} ${RR}/src/snd)
target_link_libraries(rc ${SDL2_LIBRARIES} ${RC_GL_LIB} ZLIB::ZLIB ${RC_NET_LIB} m)
