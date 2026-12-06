# packaging/ios/CMakeLists.txt -- ONE GAME as an iOS app (docs/APPLE.md). packaging/ios/build-ios.sh configures it per game:
#
#   cmake -S packaging/ios -B build-ios/<game>-<sdk> -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator|iphoneos
#         -DIOS_DEPS=<SDL2 + gl4es for that SDK> -DGAME_DIR=raverace -DGAME_TARGET=rr -DIOS_NAME="Rave Racer" ...
#
# It builds the game from the game's OWN CMakeLists (add_subdirectory), unchanged, and only adds to its target:
#   the iOS layer (ios_main.m: folders, audio session, ROM import; ios_glue.c: SDL/OpenGL ES/gl4es; ios_touch.m: touch
#   controls), gl4es under the engine's OpenGL calls, SDL2 for iOS, and the app bundle (Info.plist.in).
#
# With CMAKE_SYSTEM_NAME=visionOS (build-ios.sh --vision-sim / --vision / --vision-xcode) the same game is an Apple Vision Pro
# app: a window in the Shared Space held to the picture's shape, stereo 3D through a RealityKit layer, spatial controllers
# (ios_vision.m, vision_stereo.swift; docs/APPLE.md).
cmake_minimum_required(VERSION 3.28)
if(CMAKE_SYSTEM_NAME STREQUAL "visionOS")
  set(IOS_VISION ON)
  # CMake does not derive swiftc's target from the visionOS sysroot
  if(NOT CMAKE_OSX_DEPLOYMENT_TARGET)
    set(CMAKE_OSX_DEPLOYMENT_TARGET 26.0)
  endif()
  if(CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")
    set(CMAKE_Swift_COMPILER_TARGET "arm64-apple-xros${CMAKE_OSX_DEPLOYMENT_TARGET}-simulator")
  else()
    set(CMAKE_Swift_COMPILER_TARGET "arm64-apple-xros${CMAKE_OSX_DEPLOYMENT_TARGET}")
  endif()
  project(namco2x_ios C OBJC Swift)
else()
  set(IOS_VISION OFF)
  project(namco2x_ios C OBJC)
endif()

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
if(IOS_VISION)
  set(IOS_MIN ${CMAKE_OSX_DEPLOYMENT_TARGET})
endif()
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
add_compile_options("$<$<COMPILE_LANGUAGE:C,CXX,OBJC,OBJCXX>:SHELL:-include ${IOS_DIR}/ios_prefix.h>"     # (not the visionOS Swift layer: swiftc takes neither)
                    "$<$<COMPILE_LANGUAGE:C,CXX,OBJC,OBJCXX>:SHELL:-idirafter ${IOS_GL4ES_SRC}/include>")
include_directories(${CMAKE_BINARY_DIR}/ios_gen ${IOS_DEPS}/include)
add_compile_definitions(NAMCO2X_IOS)
if(IOS_VISION)
  add_compile_definitions(NAMCO2X_VISION)        # the engine's stereo pass and the window's shape (engine/eng_stereo.h)
endif()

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
set(IOS_SRC ${IOS_DIR}/ios_main.m ${IOS_DIR}/ios_touch.m)
if(IOS_VISION)
  if(NOT IOS_GL STREQUAL "metalangle")
    message(FATAL_ERROR "visionOS has no OpenGL ES of its own: IOS_GL=metalangle")
  endif()
  list(APPEND IOS_SRC ${IOS_DIR}/ios_vision.m)
  # the RealityKit layer (stereo picture, crosshairs, controller tracking): its APIs have no Objective-C form
  add_library(namco_vision_swift STATIC ${IOS_DIR}/vision_stereo.swift)
  set_target_properties(namco_vision_swift PROPERTIES Swift_LANGUAGE_VERSION 6)
  target_sources(${GAME_TARGET} PRIVATE ${IOS_DIR}/StereoMaterial.usda)
  set_source_files_properties(${IOS_DIR}/StereoMaterial.usda TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
endif()
target_sources(${GAME_TARGET} PRIVATE ${IOS_SRC} ${IOS_GL_SRC})
set_source_files_properties(${IOS_SRC} ${IOS_GL_SRC}
    TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES COMPILE_DEFINITIONS NAMCO_IOS_SHIM_IMPL)
set_source_files_properties(${IOS_SRC} TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
if(IOS_VISION)
  set_source_files_properties(${IOS_DIR}/ios_vision.m TARGET_DIRECTORY ${GAME_TARGET} PROPERTIES
      COMPILE_OPTIONS "-fobjc-arc;-I${IOS_METALANGLE_SRC}/include")
endif()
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
if(IOS_VISION)
  # the Swift layer: its runtime, and the frameworks it uses
  # (clang links the app, as for iOS; the Swift objects name the runtime libraries they need, found in the SDK and the toolchain)
  set_property(TARGET ${GAME_TARGET} APPEND PROPERTY LINK_LIBRARIES namco_vision_swift "-framework RealityKit" "-framework ARKit"
      "-framework SwiftUI" "-framework GameController")
  if(CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")
    set(SWIFT_PLATFORM xrsimulator)
  else()
    set(SWIFT_PLATFORM xros)
  endif()
  execute_process(COMMAND xcrun --find swiftc OUTPUT_VARIABLE SWIFTC OUTPUT_STRIP_TRAILING_WHITESPACE)
  get_filename_component(SWIFT_TOOLCHAIN "${SWIFTC}" DIRECTORY)
  get_filename_component(SWIFT_TOOLCHAIN "${SWIFT_TOOLCHAIN}" DIRECTORY)
  execute_process(COMMAND xcrun --sdk ${SWIFT_PLATFORM} --show-sdk-path OUTPUT_VARIABLE SWIFT_SDK OUTPUT_STRIP_TRAILING_WHITESPACE)
  target_link_options(${GAME_TARGET} PRIVATE "-L${SWIFT_SDK}/usr/lib/swift" "-L${SWIFT_TOOLCHAIN}/lib/swift/${SWIFT_PLATFORM}")
  set_target_properties(${GAME_TARGET} PROPERTIES LINKER_LANGUAGE C)
endif()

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
if(IOS_VISION)
  if(CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")
    set(IOS_PLATFORM XRSimulator)
  else()
    set(IOS_PLATFORM XROS)
  endif()
  configure_file(${IOS_DIR}/Info-visionOS.plist.in ${CMAKE_BINARY_DIR}/Info.plist @ONLY)
else()
  configure_file(${IOS_DIR}/Info.plist.in ${CMAKE_BINARY_DIR}/Info.plist @ONLY)
endif()
set_target_properties(${GAME_TARGET} PROPERTIES
    MACOSX_BUNDLE YES
    MACOSX_BUNDLE_INFO_PLIST ${CMAKE_BINARY_DIR}/Info.plist
    OUTPUT_NAME ${GAME_TARGET}
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER ${IOS_BUNDLE_ID}
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
    XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET ${IOS_MIN}
    XCODE_ATTRIBUTE_CODE_SIGN_STYLE Automatic
    XCODE_ATTRIBUTE_ENABLE_BITCODE NO)
if(IOS_VISION)
  set_target_properties(${GAME_TARGET} PROPERTIES
      XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "7"
      XCODE_ATTRIBUTE_XROS_DEPLOYMENT_TARGET ${IOS_MIN})
endif()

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
  set(ICON_DEVICES --target-device iphone --target-device ipad)
  if(IOS_VISION)
    # Apple Vision Pro's icon is a stack of layers the system moves apart in depth: the game's icon at the back, an empty
    # (clear) layer in front -- the stack needs two
    file(REMOVE_RECURSE ${XC}/AppIcon.appiconset)
    set(S ${XC}/AppIcon.solidimagestack)
    file(WRITE ${S}/Contents.json "{\"info\":{\"author\":\"xcode\",\"version\":1},"
         "\"layers\":[{\"filename\":\"Front.solidimagestacklayer\"},{\"filename\":\"Back.solidimagestacklayer\"}]}\n")
    foreach(layer Front Back)
      string(TOLOWER ${layer} f)
      file(WRITE ${S}/${layer}.solidimagestacklayer/Contents.json "{\"info\":{\"author\":\"xcode\",\"version\":1}}\n")
      file(WRITE ${S}/${layer}.solidimagestacklayer/Content.imageset/Contents.json
           "{\"images\":[{\"filename\":\"${f}.png\",\"idiom\":\"vision\",\"scale\":\"2x\"}],\"info\":{\"author\":\"xcode\",\"version\":1}}\n")
    endforeach()
    execute_process(COMMAND sips -s format png -z 1024 1024 ${IOS_ICON} --out ${S}/Back.solidimagestacklayer/Content.imageset/back.png
                    OUTPUT_QUIET RESULT_VARIABLE rc)
    execute_process(COMMAND python3 ${IOS_DIR}/clear_png.py 1024 ${S}/Front.solidimagestacklayer/Content.imageset/front.png
                    RESULT_VARIABLE rc2)
    if(NOT rc EQUAL 0 OR NOT rc2 EQUAL 0)
      message(FATAL_ERROR "could not make the visionOS icon from ${IOS_ICON}")
    endif()
    set(ICON_DEVICES --target-device vision)
  endif()
  if(CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")       # CMake has made the SDK name a path by now
    set(ICON_PLATFORM iphonesimulator)
    if(IOS_VISION)
      set(ICON_PLATFORM xrsimulator)
    endif()
  else()
    set(ICON_PLATFORM iphoneos)
    if(IOS_VISION)
      set(ICON_PLATFORM xros)
    endif()
  endif()
  execute_process(COMMAND xcrun actool --compile ${XO} --platform ${ICON_PLATFORM}
                          --minimum-deployment-target ${IOS_MIN} ${ICON_DEVICES}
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
