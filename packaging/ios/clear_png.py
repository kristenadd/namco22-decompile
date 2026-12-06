#!/usr/bin/env python3
"""clear_png.py SIZE OUT -- a fully transparent SIZE x SIZE PNG (the front layer of the visionOS icon stack,
packaging/ios/CMakeLists.txt). Standard library only."""
import struct, sys, zlib
n, out = int(sys.argv[1]), sys.argv[2]
def chunk(t, d):
    return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
raw = b''.join(b'\0' + b'\0' * (4 * n) for _ in range(n))
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', n, n, 8, 6, 0, 0, 0)) + \
      chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
open(out, 'wb').write(png)
