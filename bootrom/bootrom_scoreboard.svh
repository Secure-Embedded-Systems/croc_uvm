// Checks every bootrom access against the golden image assembled from bootrom.S
// (bootrom_golden.hex, see gen_bootrom_hex.sh):
//  - reads of an implemented word return it with err=0,
//  - reads of an unimplemented word return err=1,
//  - every write returns err=1 and changes nothing (later reads still match).
// The ROM decodes byte address bits [11:2]; the 16 KiB window it gets from the
// peripheral demux therefore shows the same 4 KiB four times. The model does the same.
class bootrom_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(bootrom_scoreboard)

  uvm_analysis_imp #(obi_item, bootrom_scoreboard) obi_imp;

  bit [32:0]   golden[1024];   // [32] = implemented, [31:0] = word
  string       hex_file = "../bootrom/bootrom_golden.hex";
  int unsigned n_words, n_reads, n_err_reads, n_writes;
  bit          seen[1024];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    obi_imp = new("obi_imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    void'($value$plusargs("BOOTROM_HEX=%s", hex_file));
    foreach (golden[i]) golden[i] = '0;
    $readmemh(hex_file, golden);
    foreach (golden[i]) if (golden[i][32]) n_words++;
    if (n_words == 0)
      `uvm_fatal("BOOTROM_SB", $sformatf("Could not load %s (run from verif/sim, or pass +BOOTROM_HEX=<file>)", hex_file))
    `uvm_info("BOOTROM_SB", $sformatf("Golden image %s: %0d implemented words", hex_file, n_words), UVM_LOW)
  endfunction

  function bit implemented(int unsigned idx);
    return golden[idx][32];
  endfunction

  function void write(obi_item it);
    int unsigned idx = it.addr[11:2];
    if (it.we) begin
      n_writes++;
      if (it.err !== 1'b1)
        `uvm_error("BOOTROM_SB", $sformatf("Write to the ROM was accepted (err=0): %s", it.convert2string()))
      return;
    end
    n_reads++;
    if (!implemented(idx)) begin
      n_err_reads++;
      if (it.err !== 1'b1)
        `uvm_error("BOOTROM_SB", $sformatf("Read of unimplemented word %03h returned err=0, rdata=%08h", idx * 4, it.rdata))
      return;
    end
    seen[idx] = 1;
    if (it.err !== 1'b0)
      `uvm_error("BOOTROM_SB", $sformatf("Read of ROM word %03h returned err=1", idx * 4))
    if (it.rdata !== golden[idx][31:0])
      `uvm_error("BOOTROM_SB", $sformatf("ROM word %03h = %08h, bootrom.S has %08h (%s)",
                 idx * 4, it.rdata, golden[idx][31:0], it.convert2string()))
  endfunction

  function void report_phase(uvm_phase phase);
    int unsigned covered;
    foreach (seen[i]) covered += seen[i];
    `uvm_info("BOOTROM_SB", $sformatf("Checked: %0d reads (%0d to unimplemented words), %0d writes; %0d of %0d ROM words read",
              n_reads, n_err_reads, n_writes, covered, n_words), UVM_LOW)
  endfunction
endclass
