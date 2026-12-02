// SeedEntries.java -- Ghidra headless pre-script for tools/lift/lift.py: the entry points auto-analysis cannot find on its
// own in a raw ROM image -- the reset PC and every exception/interrupt vector that points into the ROM -- plus a seeds file
// ('#' comments): "F addr" a function entry (a call target), "D addr" an instruction to disassemble (an executed address
// reached only through a computed jump), a bare "addr" = F. <game>/tools/mame/cov.py writes it from MAME traces.
// "J addr" / "JF addr": a jump-table target found statically (jumptables.py). It can be wrong (a table read past its end), so
// these go LAST: Ghidra never overwrites an instruction, so a wrong one cannot displace code the trusted seeds found.
//@category namco2x
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.*;
import java.io.*;
import java.nio.file.*;
import java.util.*;

public class SeedEntries extends GhidraScript {
    @Override
    public void run() throws Exception {
        List<Long> seeds = new ArrayList<>(), dis = new ArrayList<>(), jt = new ArrayList<>(), jtf = new ArrayList<>();
        long romEnd = currentProgram.getMaxAddress().getOffset();
        String[] args = getScriptArgs();
        /* a second argument: the game's copies.txt (romimage.py) -- each block the program copies out of its ROM and runs at
           another address, mapped there too, so its code is disassembled and lifted at the addresses it runs at */
        if (args.length > 1 && Files.exists(Paths.get(args[1])))
            for (String l : Files.readAllLines(Paths.get(args[1]))) {
                String[] p = l.replaceAll("#.*", "").trim().split("\\s+");
                if (p.length != 3) continue;
                long run = Long.parseLong(p[0], 16), off = Long.parseLong(p[1], 16);
                int n = Integer.parseInt(p[2], 16);
                byte[] b = getBytes(toAddr(off), n);
                ghidra.program.model.mem.MemoryBlock mb = createMemoryBlock(String.format("copy_%X", run), toAddr(run), b, false);
                mb.setExecute(true);
                println(String.format("copy: ROM %X..%X mapped at %X", off, off + n - 1, run));
            }
        for (int v = 1; v < 64; v++) {                       /* vector 1 = reset PC; 2.. = exceptions, autovectors, traps */
            long a = getInt(toAddr(v * 4)) & 0xFFFFFFFFL;
            if (a >= 0x400 && a < romEnd && (a & 1) == 0) seeds.add(a);
        }
        if (args.length > 0 && Files.exists(Paths.get(args[0])))
            for (String l : Files.readAllLines(Paths.get(args[0]))) {
                l = l.replaceAll("#.*", "").trim();
                if (l.isEmpty()) continue;
                String[] p = l.split("\\s+");
                if (p.length == 2 && p[0].equals("D")) dis.add(Long.parseLong(p[1], 16));
                else if (p.length == 2 && p[0].equals("J")) jt.add(Long.parseLong(p[1], 16));
                else if (p.length == 2 && p[0].equals("JF")) jtf.add(Long.parseLong(p[1], 16));
                else seeds.add(Long.parseLong(p[p.length - 1].replaceFirst("^0x", ""), 16));
            }
        int nd = 0;
        for (long a : new TreeSet<>(seeds)) {                       /* trusted: function entries */
            Address ad = toAddr(a);
            disassemble(ad);
            if (getFunctionAt(ad) == null) createFunction(ad, null);
        }
        for (long a : new TreeSet<>(dis)) {                         /* trusted: executed instructions */
            Address ad = toAddr(a);
            if (getInstructionAt(ad) == null && getInstructionContaining(ad) == null) { disassemble(ad); nd++; }
        }
        for (long a : new TreeSet<>(jtf)) {                         /* table targets, last */
            Address ad = toAddr(a);
            if (getInstructionContaining(ad) != null && getInstructionAt(ad) == null) continue;
            disassemble(ad); nd++;
            if (getInstructionAt(ad) != null && getFunctionAt(ad) == null) createFunction(ad, null);
        }
        for (long a : new TreeSet<>(jt)) {
            Address ad = toAddr(a);
            if (getInstructionAt(ad) == null && getInstructionContaining(ad) == null) { disassemble(ad); nd++; }
        }
        println("seeded " + new TreeSet<>(seeds).size() + " entry points, disassembled at " + nd + " more addresses");
    }
}
