// Stands in for the CPU on the debug module's memory port. It follows the protocol
// of the riscv-dbg debug ROM (debug spec 0.13, "execution-based" debugging):
//   - debug_req rises      -> write the hart ID to HALTED (0x100)
//   - while halted, poll FLAGS (0x400 + hart): go -> write GOING (0x108), read
//     WHERETO (0x300) and run from the jump target; resume -> write RESUMING (0x110)
//   - ebreak ends a command (re-entry writes HALTED again); an illegal instruction
//     writes EXCEPTION (0x118) first.
// The code that the DM serves (abstract-command slots, program buffer) is fetched over
// OBI and executed by a small RV32I interpreter, so a register value written through
// an abstract command really ends up in regs[], and a register read really travels
// back through the DM's data0 slot. The decoder is written from the RISC-V ISA spec,
// not from the DM sources.
class hart_emu extends uvm_component;
  `uvm_component_utils(hart_emu)

  localparam bit [31:0] HALTED    = 32'h100;
  localparam bit [31:0] GOING     = 32'h108;
  localparam bit [31:0] RESUMING  = 32'h110;
  localparam bit [31:0] EXCEPTION = 32'h118;
  localparam bit [31:0] WHERETO   = 32'h300;
  localparam bit [31:0] FLAGS     = 32'h400;
  localparam bit [31:0] HART_ID   = 32'h0;

  virtual debug_if vif;
  obi_bus          bus;

  bit [31:0] regs[32];
  bit [31:0] csrs[bit [11:0]];
  bit        halted;
  int unsigned n_halts, n_resumes, n_cmds, n_instr, n_exceptions;
  string       last_trace;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void randomize_regs();
    foreach (regs[i]) regs[i] = (i == 0) ? 0 : $urandom();
  endfunction

  task run_phase(uvm_phase phase);
    randomize_regs();
    wait (vif.rst_n === 1'b1);
    forever begin
      if (vif.ndmreset === 1'b1) begin          // core held in reset
        halted = 0;
        @(posedge vif.clk);
        continue;
      end
      if (!halted) begin
        if (vif.debug_req === 1'b1) enter_debug();
        else @(posedge vif.clk);
        continue;
      end
      poll_flags();
    end
  endtask

  task enter_debug();
    bus.wr(HALTED, HART_ID);
    if (!halted) n_halts++;
    halted = 1;
  endtask

  task poll_flags();
    bit [31:0] f;
    bus.rd(FLAGS + (HART_ID & ~3), f);
    f = f >> (8 * (HART_ID & 3));
    if (f[0]) begin                              // go: run the abstract command
      bus.wr(GOING, HART_ID);
      n_cmds++;
      execute_from(WHERETO);
    end else if (f[1]) begin                     // resume
      bus.wr(RESUMING, HART_ID);
      halted = 0;
      n_resumes++;
      repeat (4) @(posedge vif.clk);             // leave debug mode before looking at debug_req again
    end else begin
      repeat ($urandom_range(0, 3)) @(posedge vif.clk);
    end
  endtask

  // ---------------------------------------------------------------- RV32I subset
  function bit [31:0] imm_i(bit [31:0] ins); return {{20{ins[31]}}, ins[31:20]}; endfunction
  function bit [31:0] imm_s(bit [31:0] ins); return {{20{ins[31]}}, ins[31:25], ins[11:7]}; endfunction
  function bit [31:0] imm_j(bit [31:0] ins);
    return {{12{ins[31]}}, ins[19:12], ins[20], ins[30:21], 1'b0};
  endfunction

  function void set_reg(bit [4:0] rd, bit [31:0] v);
    if (rd != 0) regs[rd] = v;
  endfunction

  function bit [31:0] csr(bit [11:0] a);
    return csrs.exists(a) ? csrs[a] : 32'h0;
  endfunction

  task load(bit [2:0] f3, bit [31:0] a, output bit [31:0] v, output bit ok);
    bit [31:0] w;
    ok = 1;
    bus.rd({a[31:2], 2'b00}, w);
    w = w >> (8 * a[1:0]);
    case (f3)
      3'b000: v = {{24{w[7]}}, w[7:0]};
      3'b001: v = {{16{w[15]}}, w[15:0]};
      3'b010: v = w;
      3'b100: v = {24'h0, w[7:0]};
      3'b101: v = {16'h0, w[15:0]};
      default: ok = 0;
    endcase
  endtask

  task store(bit [2:0] f3, bit [31:0] a, bit [31:0] v, output bit ok);
    ok = 1;
    case (f3)
      3'b000: bus.wr({a[31:2], 2'b00}, v << (8 * a[1:0]), 4'b0001 << a[1:0]);
      3'b001: bus.wr({a[31:2], 2'b00}, v << (8 * a[1:0]), 4'b0011 << a[1:0]);
      3'b010: bus.wr({a[31:2], 2'b00}, v, 4'hF);
      default: ok = 0;
    endcase
  endtask

  // Runs from 'pc' until ebreak (back to the halt loop) or an illegal instruction.
  task execute_from(bit [31:0] pc);
    bit [31:0] ins, v, t;
    bit        ok;
    last_trace = "";
    for (int n = 0; n < 64; n++) begin
      bus.rd(pc, ins);
      last_trace = {last_trace, $sformatf(" %03h:%08h", pc[11:0], ins)};
      n_instr++;
      ok = 1;
      case (ins[6:0])
        7'h13: begin                                         // OP-IMM
          case (ins[14:12])
            3'b000: set_reg(ins[11:7], regs[ins[19:15]] + imm_i(ins));                       // addi
            3'b001: if (ins[31:25] == 0) set_reg(ins[11:7], regs[ins[19:15]] << ins[24:20]);  // slli
                    else ok = 0;
            3'b101: if (ins[31:25] == 0) set_reg(ins[11:7], regs[ins[19:15]] >> ins[24:20]);  // srli
                    else ok = 0;
            default: ok = 0;
          endcase
          pc += 4;
        end
        7'h17: begin set_reg(ins[11:7], pc + {ins[31:12], 12'h0}); pc += 4; end            // auipc
        7'h37: begin set_reg(ins[11:7], {ins[31:12], 12'h0}); pc += 4; end                 // lui
        7'h6F: begin set_reg(ins[11:7], pc + 4); pc += imm_j(ins); end                      // jal
        7'h03: begin                                                                         // loads
          load(ins[14:12], regs[ins[19:15]] + imm_i(ins), v, ok);
          if (ok) set_reg(ins[11:7], v);
          pc += 4;
        end
        7'h23: begin                                                                         // stores
          store(ins[14:12], regs[ins[19:15]] + imm_s(ins), regs[ins[24:20]], ok);
          pc += 4;
        end
        7'h73: begin                                                                         // SYSTEM
          if (ins == 32'h0010_0073) begin                                                    // ebreak
            enter_debug();
            `uvm_info("HART", $sformatf("ran:%s", last_trace), UVM_HIGH)
            return;
          end
          case (ins[14:12])
            3'b001: begin t = csr(ins[31:20]); csrs[ins[31:20]] = regs[ins[19:15]]; set_reg(ins[11:7], t); end            // csrrw
            3'b010: begin t = csr(ins[31:20]); if (ins[19:15]) csrs[ins[31:20]] = t | regs[ins[19:15]]; set_reg(ins[11:7], t); end // csrrs
            3'b011: begin t = csr(ins[31:20]); if (ins[19:15]) csrs[ins[31:20]] = t & ~regs[ins[19:15]]; set_reg(ins[11:7], t); end // csrrc
            default: ok = 0;
          endcase
          pc += 4;
        end
        default: ok = 0;
      endcase
      if (!ok) begin
        `uvm_info("HART", $sformatf("illegal instruction %08h at %03h -> exception; ran:%s",
                  ins, pc[11:0], last_trace), UVM_MEDIUM)
        n_exceptions++;
        bus.wr(EXCEPTION, 0);
        enter_debug();
        return;
      end
    end
    `uvm_error("HART", $sformatf("No ebreak after 64 instructions:%s", last_trace))
    enter_debug();
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("HART", $sformatf("%0d halts, %0d resumes, %0d commands, %0d instructions, %0d exceptions",
              n_halts, n_resumes, n_cmds, n_instr, n_exceptions), UVM_LOW)
  endfunction
endclass
