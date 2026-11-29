/* ios_gl4es_main_fbo.c -- tells gl4es which framebuffer is "the screen" on iOS. Compiled against gl4es's own
 * headers (packaging/ios/CMakeLists.txt), apart from the rest of the iOS layer.
 *
 * On iOS there is no default framebuffer: SDL's UIKit view draws into a framebuffer object of its own, and binding
 * framebuffer 0 would draw nowhere. gl4es already maps 0 to a "main FBO" (its LIBGL_FB mode); this points that at
 * SDL's, so the engine's render targets (engine/render_target.c) return to the screen as they do on a desktop. */
#include "gl/gl4es.h"

void namco_ios_gl4es_set_main_fbo(unsigned fbo, int w, int h)
{
    glstate->fbo.mainfbo_fbo = fbo;
    glstate->fbo.mainfbo_width = glstate->fbo.mainfbo_nwidth = w;
    glstate->fbo.mainfbo_height = glstate->fbo.mainfbo_nheight = h;
}
