# tools/lift: lifting a 68020 game program to C

The System 22 games run their 68020 programs as C: every instruction lifted ahead of time, no interpreter. This folder
makes that C from a program image, for the shared runtime's `rr_*` ABI (`engine/lift_rt.h`, `engine/lift_cpu.c`):

| | |
|---|---|
| `SeedEntries.java` | Ghidra pre-script: the reset PC, the exception/interrupt vectors, and a seeds file (`F addr` a function entry, `D addr` an instruction to disassemble) |
| `ExportPcode.java` | Ghidra post-script: every function and every instruction with its **raw p-code**, one line each |
| `lift.py` | that export -> `gen/<base>_lifted.c` + `.h`: one C function per Ghidra function, one statement per p-code op |
| `romimage.py` | the program image at its run addresses: the ROM, plus each block listed in `<game>/tools/lift/copies.txt` (`RUN_ADDR ROM_OFFSET LENGTH`) that the program copies out of its ROM and runs elsewhere. Victory Lap runs ROM 0x50000.. from work RAM at 0x10010000; `lift_game.sh` maps it there in Ghidra too |

```bash
analyzeHeadless <proj dir> <name> -overwrite -import prog.bin -processor 68000:BE:32:MC68020 -loader BinaryLoader \
    -scriptPath tools/lift -preScript SeedEntries.java seeds.txt -postScript ExportPcode.java pcode.txt
python3 tools/lift/lift.py pcode.txt gen rr --rom prog.bin [--split N]
```

`lift_game.sh GAME_DIR IMAGE ENTRY` runs both steps for a game (Ghidra, then the jump tables until none adds a target, then
lift.py). Ridge Racer (`ridgerac/tools/lift.sh`) was the first game lifted with these tools, Ridge Racer 2
(`ridgera2/tools/lift.sh`) the second.

## What the C looks like

`L_<entry>_at(pc)` per function: a `switch` over the function's instructions (so a computed jump, an `rts` used as a jump,
or a resumed call lands on the right one), then each instruction as `A_<addr>: RR_INS(addr);` and its p-code as
`P_<addr>_<n>:` statements. A 68K call is a C call plus a shadow-stack entry; `rts` finds its call site there and unwinds
the C frames (`rr_return`), and an `rts` that matches no call is a jump. Calls and backward branches poll the scheduler.
`rr_jump` dispatches any address through the sorted instruction table; an odd address takes the 68K's address error (vector 3,
`rr_address_error`: the games point it at their reset entry); any other address no function owns traps with
`jump to an address that is no known instruction`, which means: add it to the seeds and lift again. Code Ghidra
disassembled but put in no function (reached only through a computed jump) becomes a function of its own (`code_<addr>`).

## Where Ghidra's p-code is wrong, and what lift.py does instead

| Instruction | Ghidra | lift.py |
|---|---|---|
| `abcd` / `sbcd` / `nbcd` | leaves the byte binary | `rr_abcd` / `rr_sbcd` |
| bit-field ops on memory | stores the field over the whole word | `rr_bf_*` |
| move from SR | composes SR in one-byte temporaries | `rr_get_sr()` |
| `rte` | a bare return | `rr_rte()` (the host saved SR when it delivered the interrupt) |
| `divu.w` / `divs.w` | writes the register on overflow | V set, register unchanged; divu's N = bit 15 of the quotient |
| `divs.l` / `divu.l` 64/32 | sign-extends the low half of Dr:Dq | zero-extends it |
| `cmp2` / `chk2` | loads a pointer from `<ea>`, compares all of a data register, C wrong | bounds AT `<ea>`, the low byte/word of a data register, C = out of bounds modularly |
| memory-indirect `([bd,An,Xn],od)` | swaps pre- and post-indexing | the mode read from the extension word in the ROM |
| `(d,PC)` after an immediate or a second opcode word (`cmpi #`, `cmp2`) | measures PC from the word after the opcode | from the extension word itself |
| `movem.w <list>,-(An)` | steps 4 bytes per register | 2 |

The ROM image (`--rom`) is what settles the last three: lift.py reads the extension words itself.

## Checking the lifter

The other lifted games' C was made by an earlier lifter that is not in this tree. Lifting Ridge Racer 2 again and comparing
instruction by instruction with the committed `ridgera2/gen/rr_lifted.c` (with the same function entry points as seeds)
gives the same C for every instruction both have, except:

* function boundaries Ghidra drew differently (which only changes a `switch`'s range), and
* places where lift.py is more correct: the earlier lifter missed one memory-indirect instruction (0x10482, an immediate
  form) and all 16 `cmp2 (d16,PC)` sites, whose bounds it reads two bytes too early (for example 0x18104: the bounds are
  0..15, the earlier C reads code bytes `600a 0000` instead).

Ridge Racer 2's program is now lifted with these tools too (`ridgera2/tools/lift.sh`, seeded with every function entry and
instruction of the earlier lifter's output). It keeps every instruction the earlier C had except a "function" at 0xF400 that
was a table of words decoded as code (the real code starts at 0xF402), adds 351 the earlier export lacked, and fixes the
`cmp2` and memory-indirect sites above.

Seeds found statically (`jumptables.py`) can be wrong -- a table read past its end -- so `SeedEntries.java` disassembles them
after the trusted seeds: Ghidra never overwrites an instruction, so a wrong one cannot displace real code. (Before that order,
a junk table entry at 0x24844 in Ridge Racer 2 branched into the middle of 0x28844 and hid two real instructions.)

## Seeds: finding the code

In a raw ROM image Ghidra's auto-analysis finds the code reachable from the vectors by direct calls and branches, but
not what the program reaches through pointer tables and computed jumps. Two sources fill that in:

* **MAME traces** (`ridgerac/tools/mame/trace.sh`, `cov.py`): every address MAME executed while a script played the
  game (attract, a coined race, the test menu), and every call target. The same traces give the master DSP's and the
  sound MCU's coverage for their translators (`tools/gen/c25_translate.py`, `raverace/tools/gen/snd_translate.py`).
* **The lifted game itself** (`ridgerac/tools/discover.sh`): run it headless with scripted input, take every
  `no known instruction` target, add it to the seeds, lift and build again, until a whole run is clean.

Seeds are addresses only; no ROM data goes into the repository.
