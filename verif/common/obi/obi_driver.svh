// Drives one OBI request at a time (manager side) and waits for its response.
class obi_driver extends uvm_driver #(obi_item);
  `uvm_component_utils(obi_driver)

  virtual obi_if vif;
  obi_agent_cfg  cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    idle();
    @(posedge vif.rst_n);
    forever begin
      seq_item_port.get_next_item(req);
      drive(req);
      seq_item_port.item_done();
    end
  endtask

  task idle();
    vif.req   <= 1'b0;
    vif.addr  <= '0;
    vif.we    <= 1'b0;
    vif.be    <= '0;
    vif.wdata <= '0;
    vif.aid   <= '0;
  endtask

  task drive(obi_item it);
    int unsigned n;
    // Always start on a clocking-block edge: a drive issued between edges would
    // only take effect at the next edge, together with the deassertion below.
    repeat (it.delay + 1) @(vif.drv_cb);

    // A channel: hold the request until it is granted
    vif.drv_cb.req   <= 1'b1;
    vif.drv_cb.addr  <= it.addr;
    vif.drv_cb.we    <= it.we;
    vif.drv_cb.be    <= it.be;
    vif.drv_cb.wdata <= it.we ? it.wdata : 32'h0;
    vif.drv_cb.aid   <= it.aid;
    n = 0;
    do begin
      @(vif.drv_cb);
      if (++n > cfg.max_wait) `uvm_fatal("OBI_DRV", $sformatf("No gnt for %s", it.convert2string()))
    end while (!vif.drv_cb.gnt);
    vif.drv_cb.req <= 1'b0;

    // R channel: response arrives at the earliest one cycle after the grant
    n = 0;
    do begin
      @(vif.drv_cb);
      if (++n > cfg.max_wait) `uvm_fatal("OBI_DRV", $sformatf("No rvalid for %s", it.convert2string()))
    end while (!vif.drv_cb.rvalid);
    it.rdata = vif.drv_cb.rdata;
    it.rid   = vif.drv_cb.rid;
    it.err   = vif.drv_cb.err;
  endtask
endclass
