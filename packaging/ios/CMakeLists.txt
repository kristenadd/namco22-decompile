# packaging/ios/CMakeLists.txt -- ONE GAME as an iOS app (docs/APPLE.md). packaging/ios/build-ios.sh configures it per game:
#
#   cmake -S packaging/ios -B build-ios/<game>-<sdk> -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator|iphoneos
#         -DIOS_DEPS=<SDL2 + gl4es for that SDK> -DGAME_DIR=raverace -DGAME_TARGET=rr -DIOS_NAME="Rave Racer" ...
#
# It builds the game from the game's OWN CMakeLists (add_subdirectory), unchanged, and only adds to its target:
#   the iOS layer (ios_main.m: folders, audio session, ROM import; ios_glue.c: SDL/OpenGL ES/gl4es; ios_touch.m: touch
#   controls), gl4es under the engine's OpenGL calls, SDL2 for iOS, and the app bundle (Info.plist.in).
cmake_minimum_required(VERSION 3.20)
project(namco2x_ios C OBJC)

set(GAME_DIR "" CACHE STRING "the game's folder: raverace, tokyowar, ... ('.' is Prop Cycle)")
set(GAME_TARGET "" CACHE STRING "the game's CMake target: rr, tw, ... propcycl")
set(IOS_NAME "" CACHE STRING "the app's name")
set(IOS_BUNDLE_ID "" CACHE STRING "the app's bundle identifier")
set(IOS_ZIPS "" CACHE STRING "the MAME zips the game needs (a CMake list)")
set(IOS_EXTRA_ZIPS "" CACHE STRING "optional companion zips")
set(IOS_ARGS "" CACHE STRING "the game's command line (a CMake list), as the desktop launcher gives it")
set(IOS_ENV "" CACHE STRING "environment for the game (a CMake list of KEY=VALUE), as the desktop launcher sets it")
set(IOS_TOUCH "rr" CACHE STRING "touch layout (packaging/ios/ios_touch.m): rr, dirtdash, motocross, aircombat, tokyowars, twinstick, twinstick-cc, propcycle, trackball, gun, gun-esc, angler")
set(IOS_DEPS "" CACHE PATH "SDL2 and gl4es built for this SDK (build-ios.sh)")
set(IOS_GL4ES_SRC "" CACHE PATH "gl4es's source tree (its headers)")
set(IOS_VERSION "dev" CACHE STRING "version")
set(IOS_GL "eagl" CACHE STRING "OpenGL ES underneath gl4es: eagl (Apple's) or metalangle (MetalANGLE, on Metal)")
set(IOS_METALANGLE_SRC "" CACHE PATH "MetalANGLE's source tree (IOS_GL=metalangle)")
set(IOS_METALANGLE_LIB "" CACHE PATH "MetalANGLE's built static libraries for this SDK (IOS_GL=metalangle)")
set(IOS_ICON "" CACHE FILEPATH "the app icon: a square PNG, 1024 px best (build-ios.sh: packaging/steamgriddb.py)")
set(IOS_MIN 15.0)
foreach(v GAME_DIR GAME_TARGET IOS_NAME IOS_BUNDLE_ID IOS_DEPS IOS_GL4ES_SRC)
  if(NOT ${v})
    message(FATAL_ERROR "${v} is not set: use packaging/ios/build-ios.sh")
  endif()
endforeach()
get_filename_component(ROOT ${CMAKE_CURRENT_LIST_DIR}/../.. ABSOLUTE)
set(IOS_DIR ${CMAKE_CURRENT_LIST_DIR})

# --- what the game's CMakeLists find -------------------------------------------------------------------------------
set(ENV{PKG_CONFIG_PATH} "")
set(ENV{PKG_CONFIG_LIBDIR} ${IOS_DEPS}/lib/pkgconfig)                 # SDL2 for iOS, never the Mac's
set(OPENGL_gl_LIBRARY ${IOS_DEPS}/lib/libgl4es.a CACHE FILEPATH "" FORCE)     # "OpenGL" is gl4es
set(OPENGL_INCLUDE_DIR ${IOS_GL4ES_SRC}/include CACHE PATH "" FORCE)
set(SDL2_DIR ${IOS_DEPS}/lib/cmake/SDL2 CACHE PATH "" FORCE)                  # Cyber Sled: find_package(SDL2)
list(PREPEND CMAKE_FIND_ROOT_PATH ${IOS_DEPS})
set(PROPCYCL_DEV_TOOLS OFF CACHE BOOL "" FORCE)

# --- every game source: the iOS prefix (ios_prefix.h), gl4es's names, and gl4es's GL headers behind include/apple ---
execute_process(COMMAND python3 ${IOS_DIR}/gen_gl4es_names.py ${IOS_GL4ES_SRC}/src ${CMAKE_BINARY_DIR}/ios_gen/gl4es_names.h
                OUTPUT_QUIET COMMAND_ERROR_IS_FATAL ANY)
add_compile_options(-include ${IOS_DIR}/ios_prefix.h -idirafter ${IOS_GL4ES_SRC}/include)
include_directories(${CMAKE_BINARY_DIR}/ios_gen ${IOS_DEPS}/include)
add_compile_definitions(NAMCO2X_IOS)

# gl4es's "screen" framebuffer (ios_gl4es_main_fbo.c): compiled against gl4es's own headers
add_library(namco_ios_gl4es_fbo STATIC ${IOS_DIR}/ios_gl4es_main_fbo.c)
target_include_directories(namco_ios_gl4es_fbo PRIVATE ${IOS_GL4ES_SRC}/src ${IOS_GL4ES_SRC}/include)
target_compile_definitions(namco_ios_gl4es_fbo PRIVATE NOX11 NOEGL NO_GBM STATICLIB NO_LOADER NAMCO_IOS_SHIM_IMPL)

# --- the game, from its own CMakeLists ----------------------------------------------------------------------------
add_subdirectory(${ROOT}/${GAME_DIR} game)

if(IOS_GL STREQUAL "metalangle")
  if(NOT IOS_METALANGLE_SRC OR NOT IOS_METALANGLE_LIB)
    message(FATAL_ERROR "IOS_GL=metalangle needs IOS_METALANGLE_SRC and IOS_METALANGLE_LIB: use packaging/ios/build-ios.sh")
  endif()
  set(IOS_GL_SRC ${IOS_DIR}/ios_mgl.m)
  set(IOS_GL_LIBS ${IOS_METALANGLE_LIB}/libMetalANGLE_static.a "-framework Metal" "-framework IOSurface" "-framework CoreGraphics" "-lc++")
else()
  set(IOS_GL_SRC ${IOS_DIR}/ios_glue.c)
  set(IOS_GL_LIBS "-framework OpenGLES")
endif()
target_sources(${GAME_TARGET} PRIVATE ${IOS_DIR}/ios_main.m ${IOS_GL_SRC} ${IOS_DIR}/ios_touch.m)
set_source_files_properties(${IOS_DIR}/ios_main.m ${IOS_GL_SRC} ${IOS_DIR}/ios_touch.m
    TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES COMPILE_DEFINITIONS NAMCO_IOS_SHIM_IMPL)
set_source_files_properties(${IOS_DIR}/ios_main.m ${IOS_DIR}/ios_touch.m TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
if(IOS_GL STREQUAL "metalangle")
  set_source_files_properties(${IOS_GL_SRC} TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES
      COMPILE_OPTIONS "-fobjc-arc;-I${IOS_METALANGLE_SRC}/ios/xcode/MGLKit;-I${IOS_METALANGLE_SRC}/include")
endif()
target_include_directories(${GAME_TARGET} PRIVATE ${IOS_DIR} ${ROOT}/include/apple)
# (appended to the property: the games' CMakeLists use both the plain and the keyword target_link_libraries form)
# the linker's map: what File > Restart leaves alone (packaging/ios/restart_keep.py, run by build-ios.sh)
target_link_options(${GAME_TARGET} PRIVATE "-Wl,-map,${CMAKE_BINARY_DIR}/link.map")
set_property(TARGET ${GAME_TARGET} APPEND PROPERTY LINK_LIBRARIES namco_ios_gl4es_fbo ${IOS_DEPS}/lib/libgl4es.a
    "-framework UIKit" "-framework UniformTypeIdentifiers" ${IOS_GL_LIBS} "-framework QuartzCore")

# --- the app bundle ------------------------------------------------------------------------------------------------
function(xml_strings out)
  set(x "")
  foreach(s ${ARGN})
    string(APPEND x "<string>${s}</string>")
  endforeach()
  set(${out} "${x}" PARENT_SCOPE)
endfunction()
xml_strings(IOS_ZIPS_XML ${IOS_ZIPS})
xml_strings(IOS_EXTRA_ZIPS_XML ${IOS_EXTRA_ZIPS})
xml_strings(IOS_ARGS_XML ${IOS_ARGS})
xml_strings(IOS_ENV_XML ${IOS_ENV})
set(IOS_EXECUTABLE ${GAME_TARGET})
configure_file(${IOS_DIR}/Info.plist.in ${CMAKE_BINARY_DIR}/Info.plist @ONLY)
set_target_properties(${GAME_TARGET} PROPERTIES
    MACOSX_BUNDLE YES
    MACOSX_BUNDLE_INFO_PLIST ${CMAKE_BINARY_DIR}/Info.plist
    OUTPUT_NAME ${GAME_TARGET}
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER ${IOS_BUNDLE_ID}
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
    XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET ${IOS_MIN}
    XCODE_ATTRIBUTE_CODE_SIGN_STYLE Automatic
    XCODE_ATTRIBUTE_ENABLE_BITCODE NO)

# the app icon: one 1024 px PNG (build-ios.sh gives packaging/steamgriddb.py's) in an asset catalog, compiled by actool
# when CMake configures; what it makes (Assets.car, the AppIcon PNGs) goes into the bundle as resources, and the icon keys
# it reports go into Info.plist. The same for Xcode and the command-line generators.
if(IOS_ICON AND EXISTS "${IOS_ICON}")
  set(XC ${CMAKE_BINARY_DIR}/icon/Assets.xcassets)
  set(XO ${CMAKE_BINARY_DIR}/icon/out)
  file(REMOVE_RECURSE ${CMAKE_BINARY_DIR}/icon)
  file(MAKE_DIRECTORY ${XC}/AppIcon.appiconset ${XO})
  execute_process(COMMAND sips -s format png -z 1024 1024 ${IOS_ICON} --out ${XC}/AppIcon.appiconset/icon.png
                  OUTPUT_QUIET RESULT_VARIABLE rc)
  if(NOT rc EQUAL 0)
    message(FATAL_ERROR "could not make the icon from ${IOS_ICON}")
  endif()
  file(WRITE ${XC}/Contents.json "{\"info\":{\"author\":\"xcode\",\"version\":1}}\n")
  file(WRITE ${XC}/AppIcon.appiconset/Contents.json
       "{\"images\":[{\"filename\":\"icon.png\",\"idiom\":\"universal\",\"platform\":\"ios\",\"size\":\"1024x1024\"}],"
       "\"info\":{\"author\":\"xcode\",\"version\":1}}\n")
  if(CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")       # CMake has made the SDK name a path by now
    set(ICON_PLATFORM iphonesimulator)
  else()
    set(ICON_PLATFORM iphoneos)
  endif()
  execute_process(COMMAND xcrun actool --compile ${XO} --platform ${ICON_PLATFORM}
                          --minimum-deployment-target ${IOS_MIN} --target-device iphone --target-device ipad
                          --app-icon AppIcon --output-partial-info-plist ${CMAKE_BINARY_DIR}/icon/info.plist
                          --output-format human-readable-text ${XC}
                  OUTPUT_FILE ${CMAKE_BINARY_DIR}/icon/actool.log ERROR_FILE ${CMAKE_BINARY_DIR}/icon/actool.log
                  RESULT_VARIABLE rc)
  if(NOT rc EQUAL 0)
    message(FATAL_ERROR "actool failed: ${CMAKE_BINARY_DIR}/icon/actool.log")
  endif()
  execute_process(COMMAND /usr/libexec/PlistBuddy -c "Merge ${CMAKE_BINARY_DIR}/icon/info.plist" ${CMAKE_BINARY_DIR}/Info.plist
                  OUTPUT_QUIET)
  file(GLOB ICON_FILES ${XO}/*)
  target_sources(${GAME_TARGET} PRIVATE ${ICON_FILES})
  set_source_files_properties(${ICON_FILES} TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
endif()
