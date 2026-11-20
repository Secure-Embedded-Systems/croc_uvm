// Active OBI manager. Keeps up to cfg.max_out requests in flight, holds the address
// phase stable until gnt, and idles item.idle cycles before each request.
class fab_mgr_driver extends uvm_driver #(fab_item);
  `uvm_component_utils(fab_mgr_driver)

  virtual obi_fab_if     vif;    // sampled
  virtual obi_fab_drv_if dvif;   // driven
  fab_port_cfg       cfg;
  int unsigned       outstanding;
  int unsigned       n_done;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  fab_item     q[$];          // prefetched items
  fab_item     cur;            // item being issued

  task run_phase(uvm_phase phase);
    int unsigned idle_left;
    bit          driving;
    `FAB_EDGE;
    `FAB_DRIVE(req,   1'b0);
    `FAB_DRIVE(addr,  '0);
    `FAB_DRIVE(we,    1'b0);
    `FAB_DRIVE(be,    '0);
    `FAB_DRIVE(wdata, '0);
    `FAB_DRIVE(aid,   '0);
    wait (vif.rst_n === 1'b1);
    // Items are fetched from the sequencer by a separate process, so that the
    // clocked loop below never blocks and never misses a cycle.
    fork
      forever begin
        fab_item it;
        while (q.size() >= 2) @(negedge vif.clk);
        seq_item_port.get_next_item(it);
        seq_item_port.item_done();
        q.push_back(it);
      end
    join_none
    forever begin
      bit s_rvalid, s_hs;
      // Falling edge: sample (= what the next rising edge sees); act right after
      // that rising edge.
      @(negedge vif.clk);
      s_rvalid = (vif.rvalid === 1'b1);
      s_hs     = (vif.req === 1'b1 && vif.gnt === 1'b1);
      `FAB_EDGE;
      if (s_rvalid && outstanding > 0) outstanding--;
      if (driving && s_hs) begin
        outstanding++;
        n_done++;
        driving = 0;
        cur     = null;
      end
      if (cur == null && q.size() > 0) begin
        cur       = q.pop_front();
        idle_left = cur.idle;
      end
      if (driving) continue;                 // hold until gnt
      if (cur != null && idle_left == 0 && outstanding < cfg.max_out) begin
        `FAB_DRIVE(req,   1'b1);
        `FAB_DRIVE(addr,  cur.addr);
        `FAB_DRIVE(we,    cur.we);
        `FAB_DRIVE(be,    cur.be);
        `FAB_DRIVE(wdata, cur.wdata);
        `FAB_DRIVE(aid,   cur.aid);
        driving     = 1;
      end else begin
        `FAB_DRIVE(req, 1'b0);
        if (cur != null && idle_left > 0) idle_left--;
      end
    end
  endtask

  // True when every item has been issued and accepted.
  function bit idle();
    return q.size() == 0 && cur == null;
  endfunction
endclass
