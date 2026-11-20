// Reference model of the SoC control registers.
//
//  0x00 BOOTADDR    R/W  32 bit, reset = croc_pkg::BootAddr
//  0x04 FETCHEN     R/W  bit 0,  reset = 1, drives fetch_en_o
//  0x08 CORESTATUS  R/W  32 bit, reset = 0
//  0x0C BOOTMODE    R/W  bit 0,  reset = 0
//  0x10 SRAM_DLY    R/W  bit 0,  reset = 0, drives sram_dly_o
//  0x14 INFO        RO   hardware configuration word
//  other            error response (reads return 0xBADCAB1E)
//
// The block decodes only address bits [4:2], so the six registers repeat every
// 32 bytes across the 4 KiB window; the model follows that.
//
// Byte enables follow the OBI spec: bytes whose enable is 0 keep their old value,
// and the 1-bit registers only change when be[0] = 1. Run with +SOC_CTRL_RTL_BE to
// model what the RTL does instead (disabled bytes are written as 0).
//
// OBI transactions and output samples are merged in clock order, so the outputs
// are checked every cycle against the model state at that cycle.
`uvm_analysis_imp_decl(_obi)
`uvm_analysis_imp_decl(_smp)

class soc_ctrl_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(soc_ctrl_scoreboard)

  uvm_analysis_imp_obi #(obi_item,        soc_ctrl_scoreboard) obi_imp;
  uvm_analysis_imp_smp #(soc_ctrl_sample, soc_ctrl_scoreboard) smp_imp;

  obi_item        obi_q[$];
  soc_ctrl_sample smp_q[$];

  bit [31:0] bootaddr   = croc_pkg::BootAddr;
  bit        fetchen    = 1'b1;
  bit [31:0] corestatus = '0;
  bit        bootmode   = 1'b0;
  bit        sram_dly   = 1'b0;

  bit          rtl_be;
  int unsigned n_reads, n_writes, n_cycles;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    obi_imp = new("obi_imp", this);
    smp_imp = new("smp_imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    rtl_be = $test$plusargs("SOC_CTRL_RTL_BE");
    if (rtl_be) `uvm_info("SOC_CTRL_SB", "Modelling the RTL's byte-enable behaviour (+SOC_CTRL_RTL_BE)", UVM_LOW)
  endfunction

  function void write_obi(obi_item it); obi_q.push_back(it); endfunction

  function void write_smp(soc_ctrl_sample s);
    smp_q.push_back(s);
    while (smp_q.size() && smp_q[0].cycle + 2 <= s.cycle) begin
      soc_ctrl_sample x = smp_q.pop_front();
      while (obi_q.size() && obi_q[0].a_cycle < x.cycle) apply_obi(obi_q.pop_front());
      check_outputs(x);
    end
  endfunction

  function bit [31:0] merge32(bit [31:0] old, obi_item it);
    bit [31:0] m = {{8{it.be[3]}}, {8{it.be[2]}}, {8{it.be[1]}}, {8{it.be[0]}}};
    if (rtl_be) return it.wdata & m;
    return (old & ~m) | (it.wdata & m);
  endfunction

  function bit merge1(bit old, obi_item it);
    if (rtl_be) return it.wdata[0] & it.be[0];
    return it.be[0] ? it.wdata[0] : old;
  endfunction

  function void apply_obi(obi_item it);
    bit [11:0] off = {it.addr[4:2], 2'b00};   // 32-byte decode, see header
    bit        exp_err = 0;
    bit [31:0] exp = 0;
    string     name;

    case (off)
      BOOTADDR_OFF:   name = "BOOTADDR";
      FETCHEN_OFF:    name = "FETCHEN";
      CORESTATUS_OFF: name = "CORESTATUS";
      BOOTMODE_OFF:   name = "BOOTMODE";
      SRAM_DLY_OFF:   name = "SRAM_DLY";
      INFO_OFF:       name = "INFO";
      default:        name = $sformatf("offset %03h", it.addr[11:0]);
    endcase

    if (it.we) begin
      n_writes++;
      case (off)
        BOOTADDR_OFF:   bootaddr   = merge32(bootaddr, it);
        FETCHEN_OFF:    fetchen    = merge1(fetchen, it);
        CORESTATUS_OFF: corestatus = merge32(corestatus, it);
        BOOTMODE_OFF:   bootmode   = merge1(bootmode, it);
        SRAM_DLY_OFF:   sram_dly   = merge1(sram_dly, it);
        default:        exp_err    = 1;   // INFO is read-only, the rest is unmapped
      endcase
      if (it.err !== exp_err)
        `uvm_error("SOC_CTRL_SB", $sformatf("%s write err=%0d, expected %0d: %s", name, it.err, exp_err, it.convert2string()))
      return;
    end

    n_reads++;
    case (off)
      BOOTADDR_OFF:   exp = bootaddr;
      FETCHEN_OFF:    exp = {31'h0, fetchen};
      CORESTATUS_OFF: exp = corestatus;
      BOOTMODE_OFF:   exp = {31'h0, bootmode};
      SRAM_DLY_OFF:   exp = {31'h0, sram_dly};
      INFO_OFF:       exp = expected_info();
      default: begin
        exp_err = 1;
        exp     = 32'hBADCAB1E;
      end
    endcase
    if (it.err !== exp_err)
      `uvm_error("SOC_CTRL_SB", $sformatf("%s read err=%0d, expected %0d: %s", name, it.err, exp_err, it.convert2string()))
    if (it.rdata !== exp)
      `uvm_error("SOC_CTRL_SB", $sformatf("%s read %08h, expected %08h: %s", name, it.rdata, exp, it.convert2string()))
  endfunction

  function void check_outputs(soc_ctrl_sample s);
    n_cycles++;
    if (s.fetch_en !== fetchen)
      `uvm_error("SOC_CTRL_SB", $sformatf("fetch_en_o=%0b, expected %0b @%0d", s.fetch_en, fetchen, s.cycle))
    if (s.sram_dly !== sram_dly)
      `uvm_error("SOC_CTRL_SB", $sformatf("sram_dly_o=%0b, expected %0b @%0d", s.sram_dly, sram_dly, s.cycle))
  endfunction

  function void check_phase(uvm_phase phase);
    while (smp_q.size()) begin
      soc_ctrl_sample x = smp_q.pop_front();
      while (obi_q.size() && obi_q[0].a_cycle < x.cycle) apply_obi(obi_q.pop_front());
      check_outputs(x);
    end
    while (obi_q.size()) apply_obi(obi_q.pop_front());
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SOC_CTRL_SB", $sformatf("Checked: %0d reads, %0d writes, %0d cycles of outputs",
              n_reads, n_writes, n_cycles), UVM_LOW)
  endfunction
endclass
