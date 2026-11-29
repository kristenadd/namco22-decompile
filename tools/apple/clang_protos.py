#!/usr/bin/env python3
"""clang_protos.py SRC.c OUT.c -- a clang build's wrapper for one of Prop Cycle's transpiled files.

The transpiled game_*.c files call functions before they are defined, then define them with another return
type (void). gcc's gnu89 mode allows that; clang (Apple's compiler, the only one that targets iOS) rejects it
as "conflicting types". This writes OUT.c: the source's own #include lines, a prototype for every function
the source defines inserted just before its first function definition (after its includes and typedefs),
with #line directives so errors and debug info still point at SRC.c. The source itself is not changed, and a gcc build never uses
this (CMakeLists.txt switches to the wrappers for clang only). See docs/APPLE.md.
"""
import os, re, sys

src, out = sys.argv[1], sys.argv[2]
text = open(src, encoding='utf-8', errors='replace').read()
# drop comments, so a commented-out definition is not picked up
# (blanked to spaces of the same length, so offsets in `code` are offsets in `text`)
blank = lambda m: re.sub(r'[^\n]', ' ', m.group(0))
code = re.sub(r'/\*.*?\*/', blank, text, flags=re.S)
code = re.sub(r'//[^\n]*', blank, code)

KEYWORDS = {'if', 'while', 'for', 'switch', 'return', 'sizeof', 'else', 'do'}
# a definition: at column 0, `[static] TYPE NAME(PARAMS)` then `{` (blank lines may sit between)
defn = re.compile(r'^((?:static[ \t]+|inline[ \t]+)*[A-Za-z_][\w \t\*]*?)[ \t\*\n]+?\**([A-Za-z_]\w*)[ \t\n]*\(([^;{}()#]*)\)[ \t\n]*\{',
                  re.M)
# a declaration at column 0 later in the file (a function defined in another file) is moved up the same way
decl = re.compile(r'^((?:extern[ \t]+)?[A-Za-z_][\w \t\*]*?)[ \t\*]+?\**([A-Za-z_]\w*)[ \t]*\(([^;{}()#=]*)\)[ \t]*;', re.M)
protos, seen = [], set()
for m in defn.finditer(code):
    ret, name, params = m.group(1), m.group(2), m.group(3)
    if name in KEYWORDS or name in seen or ret.split()[0] in KEYWORDS | {'typedef'}:
        continue
    full = code[m.start():m.start(2)]           # the return type with any '*' before the name
    ret = ' '.join(full.split())
    seen.add(name)
    protos.append('%s%s(%s);' % (ret + ('' if ret.endswith('*') else ' '), name,
                                 ' '.join(params.split()) or 'void'))
for m in decl.finditer(code):
    name = m.group(2)
    if name in KEYWORDS or name in seen or m.group(1).split()[0] in KEYWORDS | {'typedef', 'return'}:
        continue
    seen.add(name)
    protos.append(' '.join(code[m.start():m.end()].split()))
first = min((m.start() for m in defn.finditer(code) if m.group(2) not in KEYWORDS), default=len(code))
line = text.count('\n', 0, first) + 1
path = os.path.abspath(src)
# A few calls only gnu89 accepts: a void function's "result" used (gcc reads whatever the return register
# held; here 0), a call with fewer arguments than the definition (here 0 for the missing one).
FIXUPS = {
    'game_dsp3d.c':  [('uVar1 = dsp_code_verify();', 'dsp_code_verify(); uVar1 = 0;')],
    'game_ending.c': [('uVar1 = state_ranking_run();', 'state_ranking_run(); uVar1 = 0;')],
    'game_title.c':  [('uVar1 = attract_advance_sub_state();', 'attract_advance_sub_state(); uVar1 = 0;'),
                      ('uVar1 = title_menu_select();', 'title_menu_select(); uVar1 = 0;'),
                      ('  attract_logo_tiles_draw();', '  attract_logo_tiles_draw(0);')],
}
head, body = text[:first], text[first:]
for a, b in FIXUPS.get(os.path.basename(src), []):
    assert a in body, 'clang_protos.py: %s no longer contains %r' % (src, a)
    body = body.replace(a, b)
with open(out + '.tmp', 'w') as f:
    f.write('#line 1 "%s"\n' % path)
    f.write(head)
    f.write('/* prototypes added by tools/apple/clang_protos.py */\n' + '\n'.join(protos) + '\n')
    f.write('#line %d "%s"\n' % (line, path))
    f.write(body)
os.replace(out + '.tmp', out)
