/* include/apple/GL/gl.h -- <GL/gl.h> on Apple platforms, where the engine's legacy OpenGL comes from elsewhere:
 *   macOS: Apple's OpenGL framework (<OpenGL/gl.h>, a 2.1 compatibility context; deprecated but present)
 *   iOS:   gl4es, which runs the same OpenGL 1.x/2.1 calls on OpenGL ES 2 (docs/APPLE.md)
 * engine/engine.cmake puts this folder on the include path for Apple builds only. */
#ifndef NAMCO2X_APPLE_GL_H
#define NAMCO2X_APPLE_GL_H
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
/* gl4es (packaging/ios/build-ios.sh builds it): on Apple it exports its functions as gl4es_glFoo only, so every
 * call is renamed first (gl4es_names.h, generated) -- the prototypes in its <GL/gl.h> below are renamed with them */
#include "gl4es_names.h"
#include_next <GL/gl.h>           /* gl4es's include/GL/gl.h */
#include <GL/glext.h>
#else
#ifndef GL_SILENCE_DEPRECATION
#define GL_SILENCE_DEPRECATION
#endif
#include <OpenGL/gl.h>
#include <OpenGL/glext.h>
#endif
#ifndef APIENTRY
#define APIENTRY            /* the calling-convention macro other platforms' gl.h define */
#endif
#ifndef APIENTRYP
#define APIENTRYP APIENTRY *
#endif
#endif
