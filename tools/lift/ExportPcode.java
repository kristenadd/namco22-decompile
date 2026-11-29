// ExportPcode.java -- Ghidra headless post-script for tools/lift/lift.py: every function and every instruction of the
// program with its raw p-code, one line each, so the lifter needs no Ghidra of its own.
//
//   analyzeHeadless <proj dir> <proj name> -import <prog.bin> -processor 68000:BE:32:MC68020 -loader BinaryLoader
//       -scriptPath tools/lift -preScript SeedEntries.java <seeds.txt> -postScript ExportPcode.java <out.txt>
//
// Output (hex addresses, no 0x):
//   U <index> <name>                                       a CALLOTHER's user-defined op
//   F <entry> <name> <thunk target or -> <body ranges lo-hi,...>
//   I <addr> <length> <flowtype> <fallthrough or -> <mnemonic and operands>
//   P <opcode> <out varnode or -> <in varnode> ...          varnode = space:offset:size, e.g. register:3c:4, const:4:4
//@category namco2x
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.*;
import ghidra.program.model.listing.*;
import ghidra.program.model.pcode.*;
import java.io.*;

public class ExportPcode extends GhidraScript {
    private static String vn(Varnode v) {
        if (v == null) return "-";
        return v.getAddress().getAddressSpace().getName() + ":" + Long.toHexString(v.getOffset()) + ":" + v.getSize();
    }
    @Override
    public void run() throws Exception {
        String[] args = getScriptArgs();
        PrintWriter w = new PrintWriter(new BufferedWriter(new FileWriter(args[0])));
        ghidra.program.model.lang.Language lang = currentProgram.getLanguage();
        for (int k = 0; k < lang.getNumberOfUserDefinedOpNames(); k++)
            w.println("U " + Integer.toHexString(k) + " " + lang.getUserDefinedOpName(k));
        FunctionManager fm = currentProgram.getFunctionManager();
        for (Function f : fm.getFunctions(true)) {
            StringBuilder b = new StringBuilder();
            for (AddressRange r : f.getBody()) {
                if (b.length() > 0) b.append(',');
                b.append(Long.toHexString(r.getMinAddress().getOffset())).append('-').append(Long.toHexString(r.getMaxAddress().getOffset()));
            }
            Function t = f.isThunk() ? f.getThunkedFunction(false) : null;
            w.println("F " + Long.toHexString(f.getEntryPoint().getOffset()) + " " + f.getName() + " " +
                      (t != null ? Long.toHexString(t.getEntryPoint().getOffset()) : "-") + " " + (b.length() > 0 ? b : "-"));
        }
        Listing listing = currentProgram.getListing();
        for (Instruction ins : listing.getInstructions(true)) {
            Address ft = ins.getFallThrough();
            w.println("I " + Long.toHexString(ins.getAddress().getOffset()) + " " + ins.getLength() + " " + ins.getFlowType().toString().replace(' ', '_') +
                      " " + (ft != null ? Long.toHexString(ft.getOffset()) : "-") + " " + ins.toString());
            for (PcodeOp op : ins.getPcode()) {
                StringBuilder b = new StringBuilder("P ").append(op.getMnemonic()).append(' ').append(vn(op.getOutput()));
                for (Varnode in : op.getInputs()) b.append(' ').append(vn(in));
                w.println(b);
            }
        }
        w.close();
        println("exported to " + args[0]);
    }
}
