// Cycle-accurate model of the CLINT (one hart), from the RISC-V CLINT layout:
//   0x0000 MSIP         R/W  bit 0 -> software_irq_o
//   0x4000 MTIMECMP lo  R/W
//   0x4004 MTIMECMP hi  R/W
//   0xBFF8 MTIME lo     RO in Croc (writes get an error response)
//   0xBFFC MTIME hi     RO in Croc
//   other               error response (reads return 0xBADCAB1E)
// timer_irq_o = (MTIME >= MTIMECMP), 64-bit unsigned.
// MTIME counts rising edges of rtc_i after a 2-flop synchronizer and an edge
// detector, so an rtc edge shows up in MTIME 3 clock cycles after it is sampled.
// Read data is registered: a read returns the state before the clock edge that
// accepts it. Byte enables follow the OBI spec.
class clint_model;
  bit [63:0] mtime, mtimecmp;
  bit        msip;
  bit        s1, s2, sq;    // synchronizer stages and edge-detect flop

  function bit timer_irq(); return mtime >= mtimecmp; endfunction

  // One rising clock edge. rtc is the input value sampled at this edge; it is the
  // OBI request accepted at this edge, or null.
  function void step(bit rtc, obi_item it, output bit [31:0] exp_rdata, output bit exp_err);
    bit [31:0] m;
    bit [63:0] mtimecmp_n = mtimecmp;
    bit        msip_n     = msip;
    bit        inc        = s2 & ~sq;

    exp_rdata = 0;
    exp_err   = 0;
    if (it != null) begin
      m = {{8{it.be[3]}}, {8{it.be[2]}}, {8{it.be[1]}}, {8{it.be[0]}}};
      case ({it.addr[15:2], 2'b00})
        MSIP_OFF:
          if (it.we) begin if (it.be[0]) msip_n = it.wdata[0]; end
          else exp_rdata = {31'h0, msip};
        MTIMECMP_LO_OFF:
          if (it.we) mtimecmp_n[31:0]  = (mtimecmp[31:0]  & ~m) | (it.wdata & m);
          else       exp_rdata = mtimecmp[31:0];
        MTIMECMP_HI_OFF:
          if (it.we) mtimecmp_n[63:32] = (mtimecmp[63:32] & ~m) | (it.wdata & m);
          else       exp_rdata = mtimecmp[63:32];
        MTIME_LO_OFF:
          if (it.we) exp_err = 1;
          else       exp_rdata = mtime[31:0];
        MTIME_HI_OFF:
          if (it.we) exp_err = 1;
          else       exp_rdata = mtime[63:32];
        default: begin
          exp_err = 1;
          if (!it.we) exp_rdata = 32'hBADCAB1E;
        end
      endcase
    end

    mtime    = mtime + inc;
    mtimecmp = mtimecmp_n;
    msip     = msip_n;
    sq = s2;  s2 = s1;  s1 = rtc;
  endfunction
endclass
