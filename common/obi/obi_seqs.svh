// Single read or write. Used through obi_bus below.
class obi_single_seq extends uvm_sequence #(obi_item);
  `uvm_object_utils(obi_single_seq)

  bit          we;
  bit [31:0]   addr;
  bit [31:0]   wdata;
  bit [3:0]    be = 4'hF;
  int unsigned id_width = 1;
  obi_item     rsp_item;

  function new(string name = "obi_single_seq");
    super.new(name);
  endfunction

  task body();
    rsp_item = obi_item::type_id::create("rsp_item");
    start_item(rsp_item);
    if (!rsp_item.randomize() with {
          we    == local::we;
          addr  == local::addr;
          wdata == local::wdata;
          be    == local::be;
          aid   <  (1 << local::id_width);
        })
      `uvm_fatal("OBI_SEQ", "randomize failed")
    finish_item(rsp_item);
  endtask
endclass

// Register-style API so tests read like software:
//   bus.write(BASE + 'h4, 32'h1);   bus.read(BASE, data);
class obi_bus extends uvm_object;
  `uvm_object_utils(obi_bus)

  obi_sequencer sqr;
  int unsigned  id_width = 1;

  function new(string name = "obi_bus");
    super.new(name);
  endfunction

  task write(bit [31:0] addr, bit [31:0] data, bit [3:0] be = 4'hF, output bit err);
    obi_single_seq s = obi_single_seq::type_id::create("wr");
    s.we = 1; s.addr = addr; s.wdata = data; s.be = be; s.id_width = id_width;
    s.start(sqr);
    err = s.rsp_item.err;
  endtask

  task read(bit [31:0] addr, output bit [31:0] data, output bit err);
    obi_single_seq s = obi_single_seq::type_id::create("rd");
    s.we = 0; s.addr = addr; s.wdata = $urandom(); s.id_width = id_width;
    s.start(sqr);
    data = s.rsp_item.rdata;
    err  = s.rsp_item.err;
  endtask

  // Convenience versions that ignore the error bit (the scoreboard still checks it).
  task wr(bit [31:0] addr, bit [31:0] data, bit [3:0] be = 4'hF);
    bit e;
    write(addr, data, be, e);
  endtask

  task rd(bit [31:0] addr, output bit [31:0] data);
    bit e;
    read(addr, data, e);
  endtask
endclass
