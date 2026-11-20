// Cycle-accurate model of the timer, written from its register description:
//  COUNT    (0x0) R/W  counts up every cycle while CTRL.enable=1
//  COMPARE  (0x4) R/W  writing it also clears COUNT; 0 means "never expire"
//  CTRL     (0x8) R/W  bit0 enable, bit1 auto-reset COUNT when it reaches COMPARE
//  STATUS   (0xC) R/W1C bit0 expired (sticky), bit1 overflow (sticky)
// expired_o / overflow_o are the sticky STATUS bits.
class timer_model;
  bit [31:0] count, compare;
  bit        enable, autoreset, expired, overflow;

  // Advance one clock cycle. If 'it' is not null, it is the OBI request that was
  // presented during this cycle; for reads, exp_rdata/exp_err are returned.
  function void step(obi_item it, output bit [31:0] exp_rdata, output bit exp_err);
    bit [31:0] m;
    bit        exp_ev = enable && (compare != 0) && (compare <= count);
    bit        ovf_ev = enable && (count == 32'hFFFF_FFFF);
    bit [31:0] count_n     = count;
    bit [31:0] compare_n   = compare;
    bit        enable_n    = enable;
    bit        autoreset_n = autoreset;
    bit        expired_n   = expired | exp_ev;
    bit        overflow_n  = overflow | ovf_ev;

    exp_rdata = 0;
    exp_err   = 0;
    if (exp_ev && autoreset) count_n = 0;
    else if (enable)         count_n = count + 1;

    if (it != null) begin
      m = {{8{it.be[3]}}, {8{it.be[2]}}, {8{it.be[1]}}, {8{it.be[0]}}};
      case ({it.addr[4:2], 2'b00})
        COUNT_OFF: begin
          if (it.we) count_n = (count & ~m) | (it.wdata & m);
          else       exp_rdata = count;
        end
        COMPARE_OFF: begin
          if (it.we) begin
            compare_n = (compare & ~m) | (it.wdata & m);
            count_n   = 0;
          end else exp_rdata = compare;
        end
        CTRL_OFF: begin
          if (it.we) begin
            if (it.be[0]) begin
              enable_n    = it.wdata[0];
              autoreset_n = it.wdata[1];
            end
          end else exp_rdata = {30'h0, autoreset, enable};
        end
        STATUS_OFF: begin
          if (it.we) begin
            if (it.be[0] && it.wdata[0]) expired_n  = 0;
            if (it.be[0] && it.wdata[1]) overflow_n = 0;
          end else exp_rdata = {30'h0, overflow, expired};
        end
        default: begin
          exp_err = 1;
          if (!it.we) exp_rdata = 32'hBADCAB1E;
        end
      endcase
    end

    count = count_n;  compare = compare_n;  enable = enable_n;
    autoreset = autoreset_n;  expired = expired_n;  overflow = overflow_n;
  endfunction
endclass
