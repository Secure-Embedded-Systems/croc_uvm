// A request issued by an active manager.
class fab_item extends uvm_sequence_item;
  `uvm_object_utils(fab_item)

  bit [31:0]   addr;
  bit          we;
  bit [ 3:0]   be;
  bit [31:0]   wdata;
  bit [ 7:0]   aid;
  int unsigned idle;   // cycles with req = 0 before this request

  function new(string name = "fab_item");
    super.new(name);
  endfunction

  function string convert2string();
    return $sformatf("%s %08h be=%b wdata=%08h aid=%0h", we ? "WR" : "RD", addr, be, wdata, aid);
  endfunction
endclass

// What a monitor saw on a port in one cycle: an accepted request or a response.
class fab_ev extends uvm_object;
  `uvm_object_utils(fab_ev)

  int unsigned port;      // index into fab_env_cfg.ports
  bit          is_rsp;
  longint      cycle;
  bit [31:0]   addr;
  bit          we;
  bit [ 3:0]   be;
  bit [31:0]   wdata;
  bit [ 7:0]   aid;
  bit [31:0]   rdata;
  bit [ 7:0]   rid;
  bit          err;

  function new(string name = "fab_ev");
    super.new(name);
  endfunction
endclass
