#!/usr/bin/env python3
"""patch_metalangle.py METALANGLE_SOURCE_DIR -- texture uploads that never wait for the GPU.

On Apple GPUs MetalANGLE's textures are CPU-accessible, so glTexSubImage2D writes into the texture directly
(Texture::replaceRegion). If the GPU still uses that texture -- a draw earlier in the frame sampled it -- it first
commits the queued commands and WAITS for the GPU to finish them. The engine's texture atlas (engine/tex_bake.c)
uploads a page's new slots between the draws that use the page, so every such upload stalled: measured with
Ridge Racer in the iOS Simulator, 30-310 ms of uploads in a frame for 0.1-0.6 M texels (ENG_HITCH=20).

MetalANGLE already has the other way, for textures the CPU cannot reach: copy the data into a staging buffer and
let a blit put it in the texture, in order with the draws (the earlier ones still sample the old texels, as GL
requires). This makes an upload to a texture the GPU is using take that path too. Idempotent.
"""
import os, sys

p = os.path.join(sys.argv[1], 'src', 'libANGLE', 'renderer', 'metal', 'TextureMtl.mm')
MARK = '/* namco2x: no GPU wait */'
s = open(p).read()
if MARK in s:
    sys.exit(0)
old = '''    if (texture->isCPUAccessible())
    {
        // If texture is CPU accessible, just call replaceRegion() directly.'''
new = '''    if (texture->isCPUAccessible() && !texture->isBeingUsedByGPU(contextMtl))  ''' + MARK + '''
    {
        // If texture is CPU accessible, just call replaceRegion() directly.'''
assert s.count(old) == 1, 'TextureMtl.mm: UploadTextureContents not found (another MetalANGLE revision?)'
s = s.replace(old, new)
open(p, 'w').write(s)
print('patched TextureMtl.mm')
