/* ios_prefix.h -- force-included (-include) into every C file of a game built for iOS by packaging/ios/CMakeLists.txt.
 * Nothing in the games changes for iOS: the few SDL calls that need an iOS twist are routed to packaging/ios/ios_glue.c here.
 *
 *   SDL_GL_CreateContext   asks for OpenGL ES 2 (what gl4es runs on) and starts gl4es on the new context
 *   SDL_GL_SwapWindow      draws the touch controls over the finished frame first (ios_touch.c)
 *   SDL_GL_GetProcAddress  gl4es's, so the engine's run-time lookups (shaders, framebuffers) get gl4es's functions
 *   SDL_GL_MakeCurrent, _DeleteContext, _GetDrawableSize, _GetCurrentWindow, _SetSwapInterval, _GetSwapInterval
 *                          SDL's own on Apple's OpenGL ES (ios_glue.c); answered from the MGLLayer on MetalANGLE (ios_mgl.m),
 *                          where SDL has no GL context to ask
 *   main                   becomes namco_game_main, which packaging/ios/ios_main.m calls once SDL's UIKit start-up has run
 *                          and the folders and ROM import are set up (every `main` in the game sources is the entry point)
 * The OpenGL calls themselves are renamed to gl4es's in include/apple/GL/gl.h. */
#ifndef NAMCO2X_IOS_PREFIX_H
#define NAMCO2X_IOS_PREFIX_H
#ifndef NAMCO_IOS_SHIM_IMPL          /* the iOS layer's own files call the real functions */
#define SDL_GL_CreateContext  namco_ios_gl_create_context
#define SDL_GL_SwapWindow     namco_ios_gl_swap_window
#define SDL_GL_GetProcAddress namco_ios_gl_get_proc_address
#define SDL_GL_MakeCurrent    namco_ios_gl_make_current
#define SDL_GL_DeleteContext  namco_ios_gl_delete_context
#define SDL_GL_GetDrawableSize namco_ios_gl_get_drawable_size
#define SDL_GL_GetCurrentWindow namco_ios_gl_get_current_window
#define SDL_GL_SetSwapInterval namco_ios_gl_set_swap_interval
#define SDL_GL_GetSwapInterval namco_ios_gl_get_swap_interval
#define SDL_MAIN_HANDLED                        /* no SDL_main renaming: ios_main.m owns main() */
#define main                  namco_game_main
#endif
#endif
