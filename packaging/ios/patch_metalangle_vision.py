#!/usr/bin/env python3
"""patch_metalangle_vision.py METALANGLE_SOURCE_DIR -- MetalANGLE's own shaders for Apple Vision Pro (visionOS).

MetalANGLE ships its internal shaders (blits, clears, mipmaps, index generation) precompiled, one metallib per
platform, in src/libANGLE/renderer/metal/shaders/compiled/mtl_default_shaders.inc: macOS, iOS, iOS Simulator, tvOS
and tvOS Simulator. visionOS is none of those (TARGET_OS_IOS is 0 there), so a visionOS build finds no shaders at all.
This compiles the same sources the way gen_mtl_internal_shaders.py does, with the visionOS and visionOS Simulator
SDKs, and adds them to the .inc as two more platforms, for each of its four variants. The rest of MetalANGLE builds
for visionOS unchanged. Idempotent: a patched file is left as it is.
"""
import os, subprocess, sys, tempfile

MARK = '// namco2x: visionOS'
NOT_VISION = ' && !(defined(TARGET_OS_VISION) && TARGET_OS_VISION) /* namco2x: visionOS */'
MARK_C = '/* namco2x: visionOS */'

# MetalANGLE's other back end, on Apple's OpenGL ES (EAGL), is compiled in too; visionOS has no OpenGL ES, so it is left
# out there (only the Metal one is used, on every platform).
lib = os.path.join(sys.argv[1], 'src', 'libANGLE')
EAGL = {os.path.join('renderer', 'gl', 'eagl', f): '#if defined(ANGLE_PLATFORM_IOS)' for f in
        ['DisplayEAGL.mm', 'WindowSurfaceEAGL.mm', 'PbufferSurfaceEAGL.cpp', 'RendererEAGL.cpp',
         'IOSurfaceSurfaceEAGL.mm', 'DeviceEAGL.cpp']}
EAGL['Display.cpp'] = '#    elif defined(ANGLE_PLATFORM_IOS) && !defined(ANGLE_PLATFORM_MACCATALYST)\n            impl = new rx::DisplayEAGL'
for f, guard in EAGL.items():
    p = os.path.join(lib, f)
    s = open(p).read()
    if MARK_C in s:
        continue
    assert s.count(guard) == 1, '%s: %r not found once (another MetalANGLE revision?)' % (f, guard)
    at = s.index(guard) + len('#') + guard[1:].index('defined(ANGLE_PLATFORM_IOS)') + len('defined(ANGLE_PLATFORM_IOS)')
    s = s[:at] + NOT_VISION + s[at:]
    open(p, 'w').write(s)

# MGLKit (MGLLayer, MGLContext): UIKit on visionOS, as on iOS
kit = os.path.join(sys.argv[1], 'ios', 'xcode', 'MGLKit', 'MGLKitPlatform.h')
s = open(kit).read()
if MARK_C not in s:
    old = '#if TARGET_OS_IOS || TARGET_OS_MACCATALYST || TARGET_OS_TV\n'
    assert s.count(old) == 1, 'MGLKitPlatform.h: the platform check not found (another MetalANGLE revision?)'
    s = s.replace(old, '#if TARGET_OS_IOS || TARGET_OS_MACCATALYST || TARGET_OS_TV || TARGET_OS_VISION  ' + MARK_C + '\n')
    open(kit, 'w').write(s)
for f in ['MGLKView.h', 'MGLKView.mm', 'MGLKViewController.mm']:
    p = os.path.join(os.path.dirname(kit), f)
    s = open(p).read()
    if MARK_C in s:
        continue
    assert '#if TARGET_OS_IOS || TARGET_OS_TV\n' in s, '%s: no iOS / tvOS block (another MetalANGLE revision?)' % f
    s = s.replace('#if TARGET_OS_IOS || TARGET_OS_TV\n', '#if TARGET_OS_IOS || TARGET_OS_TV || TARGET_OS_VISION  ' + MARK_C + '\n')
    open(p, 'w').write(s)

d = os.path.join(lib, 'renderer', 'metal', 'shaders')
inc = os.path.join(d, 'compiled', 'mtl_default_shaders.inc')
s = open(inc).read()
if MARK in s:
    sys.exit(0)

SRCS = ['blit.metal', 'clear.metal', 'gen_indices.metal', 'gen_mipmap.metal', 'copy_buffer.metal', 'visibility.metal']
# the four variants of the .inc: (variable, extra flags); the 2_1 ones are the same sources (the generator's
# version numbers only matter for macOS / iOS minimums, which visionOS is above)
VARIANTS = [('compiled_default_metallib', []), ('compiled_default_metallib_debug', ['-gline-tables-only', '-MO']),
            ('compiled_default_metallib_2_1', []), ('compiled_default_metallib_2_1_debug', ['-gline-tables-only', '-MO'])]
PLATFORMS = [('TARGET_OS_VISION && TARGET_OS_SIMULATOR', 'xrsimulator'), ('TARGET_OS_VISION', 'xros')]
ENDIF = '#endif  // TARGET_OS_OSX || TARGET_OS_MACCATALYST'


def metallib(sdk, flags, tmp):
    airs = []
    for src in SRCS:
        air = os.path.join(tmp, '%s.%s.%d.air' % (sdk, src, len(flags)))
        subprocess.check_call(['xcrun', '-sdk', sdk, 'metal'] + flags + [os.path.join(d, src), '-c', '-o', air])
        airs.append(air)
    lib = os.path.join(tmp, '%s.%d.metallib' % (sdk, len(flags)))
    subprocess.check_call(['xcrun', '-sdk', sdk, 'metallib'] + airs + ['-o', lib])
    return open(lib, 'rb').read()


with tempfile.TemporaryDirectory() as tmp:
    libs = {(sdk, len(f)): metallib(sdk, f, tmp) for _, sdk in PLATFORMS for f in ([], VARIANTS[1][1])}

# each variant's block ends at its own #endif: add the visionOS cases in front of it, in order
parts = s.split(ENDIF)
assert len(parts) == len(VARIANTS) + 1, 'mtl_default_shaders.inc: %d blocks, expected %d (another MetalANGLE revision?)' % (
    len(parts) - 1, len(VARIANTS))
out = []
for i, (var, flags) in enumerate(VARIANTS):
    assert 'constexpr uint8_t %s[]' % var in parts[i], 'mtl_default_shaders.inc: %s not where expected' % var
    add = ''
    for cond, sdk in PLATFORMS:
        data = libs[(sdk, len(flags))]
        body = ''.join('0x%02x, ' % b for b in data)
        add += '\n#elif %s  %s\n\nconstexpr uint8_t %s[]={\n%s\n};\nconstexpr size_t %s_len=sizeof(%s);\n' % (
            cond, MARK, var, body, var, var)
    out.append(parts[i] + add)
out.append(parts[-1])
open(inc, 'w').write(ENDIF.join(out))
print('patched mtl_default_shaders.inc for visionOS')
