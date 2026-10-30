// One OBI transaction: request (A channel) plus response (R channel).
class obi_item extends uvm_sequence_item;
  rand bit          we;
  rand bit [31:0]   addr;
  rand bit [3:0]    be;
  rand bit [31:0]   wdata;
  rand bit [7:0]    aid;
  rand int unsigned delay;      // idle cycles before the request

  // Filled in by the driver/monitor
  bit [31:0]        rdata;
  bit [7:0]         rid;
  bit               err;
  longint unsigned  a_cycle;    // clock edge where req && gnt was seen
  longint unsigned  r_cycle;    // clock edge where rvalid was seen

  constraint c_delay { delay inside {[0:3]}; }
  constraint c_be    { be != 4'b0000; }
  constraint c_align { addr[1:0] == 2'b00; }

  `uvm_object_utils_begin(obi_item)
    `uvm_field_int(we,    UVM_ALL_ON)
    `uvm_field_int(addr,  UVM_ALL_ON | UVM_HEX)
    `uvm_field_int(be,    UVM_ALL_ON | UVM_BIN)
    `uvm_field_int(wdata, UVM_ALL_ON | UVM_HEX)
    `uvm_field_int(aid,   UVM_ALL_ON)
    `uvm_field_int(rdata, UVM_ALL_ON | UVM_HEX)
    `uvm_field_int(rid,   UVM_ALL_ON)
    `uvm_field_int(err,   UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "obi_item");
    super.new(name);
  endfunction

  function string convert2string();
    if (we)
      return $sformatf("WR addr=%08h be=%b wdata=%08h aid=%0d -> err=%0d rid=%0d @%0d",
                       addr, be, wdata, aid, err, rid, a_cycle);
    return $sformatf("RD addr=%08h aid=%0d -> rdata=%08h err=%0d rid=%0d @%0d",
                     addr, aid, rdata, err, rid, a_cycle);
  endfunction
endclass
