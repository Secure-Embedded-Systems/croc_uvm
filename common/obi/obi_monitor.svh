// Watches the OBI port and publishes every completed transaction.
// Also checks that responses come back in order with rid == aid.
class obi_monitor extends uvm_monitor;
  `uvm_component_utils(obi_monitor)

  virtual obi_if vif;
  obi_agent_cfg  cfg;
  uvm_analysis_port #(obi_item) ap;

  obi_item         pending[$];   // granted requests waiting for their response
  longint unsigned cycle;        // clock edges seen since time 0
  int unsigned     n_rid_err;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(vif.mon_cb);
      cycle++;
      if (!vif.rst_n) begin
        pending.delete();
        continue;
      end

      // Response first: an rvalid in this cycle belongs to an earlier request.
      if (vif.mon_cb.rvalid) begin
        if (pending.size() == 0) begin
          `uvm_error("OBI_MON", "rvalid without an outstanding request")
        end else begin
          obi_item it = pending.pop_front();
          it.rdata   = vif.mon_cb.rdata;
          it.rid     = vif.mon_cb.rid;
          it.err     = vif.mon_cb.err;
          it.r_cycle = cycle;
          check_rid(it);
          `uvm_info("OBI_MON", it.convert2string(), UVM_HIGH)
          ap.write(it);
        end
      end

      if (vif.mon_cb.req && vif.mon_cb.gnt) begin
        obi_item it = obi_item::type_id::create("it");
        it.we      = vif.mon_cb.we;
        it.addr    = vif.mon_cb.addr;
        it.be      = vif.mon_cb.be;
        it.wdata   = vif.mon_cb.wdata;
        it.aid     = vif.mon_cb.aid;
        it.a_cycle = cycle;
        pending.push_back(it);
      end
    end
  endtask

  function void check_rid(obi_item it);
    bit [7:0] mask = (8'h1 << cfg.id_width) - 1;
    if (!cfg.check_rid) return;
    if ((it.rid & mask) != (it.aid & mask)) begin
      n_rid_err++;
      `uvm_error("OBI_RID", $sformatf("rid=%0d does not match aid=%0d (%s)",
                 it.rid & mask, it.aid & mask, it.convert2string()))
    end
  endfunction

  function void check_phase(uvm_phase phase);
    if (pending.size() != 0)
      `uvm_error("OBI_MON", $sformatf("%0d request(s) never got a response", pending.size()))
  endfunction
endclass
