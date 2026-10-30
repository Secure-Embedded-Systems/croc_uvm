// Line format shared by the serial driver, monitors and scoreboard.
// The scoreboard keeps it in sync with what software wrote to LCR/DLL/DLM,
// so the agent always talks to the DUT in the format it was programmed with.
class uart_cfg extends uvm_object;
  `uvm_object_utils(uart_cfg)

  int unsigned bit_cycles = 32;  // clock cycles per bit = 16 * divisor
  int unsigned word_len   = 8;   // 5..8 data bits
  bit          par_en;
  bit          par_even;         // LCR[4]
  bit          par_stick;        // LCR[5] (forced parity)
  bit          stop_bits;        // LCR[2]: 16550 meaning 0 = 1 stop bit, 1 = 2 (1.5 for 5-bit words)

  function new(string name = "uart_cfg");
    super.new(name);
  endfunction

  function void set_from_lcr(bit [7:0] lcr);
    word_len  = 5 + lcr[1:0];
    stop_bits = lcr[2];
    par_en    = lcr[3];
    par_even  = lcr[4];
    par_stick = lcr[5];
  endfunction

  function bit [7:0] mask();
    return 8'hFF >> (8 - word_len);
  endfunction

  // Parity bit the line should carry for this data (16550 definition).
  function bit parity(bit [7:0] data);
    data &= mask();
    if (par_stick) return !par_even;     // stick: EPS=0 -> 1, EPS=1 -> 0
    return par_even ? ^data : ~^data;
  endfunction

  // Expected stop time in half-bits (16550): 1 stop bit, or 2 (1.5 for 5-bit words).
  function int unsigned stop_half_bits();
    if (!stop_bits) return 2;
    return (word_len == 5) ? 3 : 4;
  endfunction

  function int unsigned frame_bits();  // start + data + parity (stop bits excluded)
    return 1 + word_len + par_en;
  endfunction

  function string convert2string();
    string p, st;
    if (!par_en)        p = "N";
    else if (par_stick) p = par_even ? "0" : "1";
    else                p = par_even ? "E" : "O";
    if (!stop_bits)          st = "1";
    else if (word_len == 5)  st = "1.5";
    else                     st = "2";
    return $sformatf("%0d%s%s @ %0d clk/bit", word_len, p, st, bit_cycles);
  endfunction

  function void do_copy(uvm_object rhs);
    uart_cfg c;
    super.do_copy(rhs);
    $cast(c, rhs);
    bit_cycles = c.bit_cycles; word_len = c.word_len; par_en = c.par_en;
    par_even = c.par_even; par_stick = c.par_stick; stop_bits = c.stop_bits;
  endfunction
endclass
