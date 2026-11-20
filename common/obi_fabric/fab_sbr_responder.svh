// Active OBI subordinate: random gnt, in-order responses after lat_min..lat_max
// cycles, optional random err. Reads return what was last written there (or a value
// derived from the address), so traffic looks like a memory, but nothing checks it:
// the scoreboard only checks that whatever it answers reaches the manager unchanged.
class fab_sbr_responder extends uvm_component;
  `uvm_component_utils(fab_sbr_responder)

  typedef struct {
    longint    ready;
    bit [31:0] rdata;
    bit [ 7:0] rid;
    bit        err;
  } rsp_t;

  virtual obi_fab_if     vif;    // sampled
  virtual obi_fab_drv_if dvif;   // driven
  fab_port_cfg       cfg;
  rsp_t              q[$];
  bit [31:0]         mem[bit [31:0]];
  longint            cycle, last_ready;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    `FAB_EDGE;
    `FAB_DRIVE(gnt, 1'b0);
    `FAB_DRIVE(rvalid, 1'b0);
    `FAB_DRIVE(rdata, '0);
    `FAB_DRIVE(rid, '0);
    `FAB_DRIVE(err, 1'b0);
    wait (vif.rst_n === 1'b1);
    forever begin
      bit        hs, we;
      bit [31:0] addr, wdata;
      bit [ 3:0] be;
      bit [ 7:0] aid;
      @(negedge vif.clk);       // sample mid-cycle
      hs = (vif.req === 1'b1 && vif.gnt === 1'b1);
      addr = vif.addr; we = vif.we; be = vif.be; wdata = vif.wdata; aid = vif.aid;
      `FAB_EDGE;       // act right after the edge the sample belongs to
      cycle++;
      if (hs) accept(addr, we, be, wdata, aid);
      if (q.size() > 0 && q[0].ready <= cycle + 1) begin
        rsp_t r = q.pop_front();
        `FAB_DRIVE(rvalid, 1'b1);
        `FAB_DRIVE(rdata, r.rdata);
        `FAB_DRIVE(rid, r.rid);
        `FAB_DRIVE(err, r.err);
      end else begin
        `FAB_DRIVE(rvalid, 1'b0);
        `FAB_DRIVE(err, 1'b0);
      end
      `FAB_DRIVE(gnt, (q.size() < cfg.sbr_max_out) && ($urandom_range(99) < cfg.gnt_pct));
    end
  endtask

  function void accept(bit [31:0] addr, bit we, bit [3:0] be, bit [31:0] wdata, bit [7:0] aid);
    rsp_t      r;
    bit [31:0] a = addr & ~32'h3;
    int unsigned lmin = cfg.lat_min < 1 ? 1 : cfg.lat_min;
    int unsigned lmax = cfg.lat_max < lmin ? lmin : cfg.lat_max;
    r.ready = cycle + $urandom_range(lmax, lmin);
    if (r.ready <= last_ready) r.ready = last_ready + 1;
    last_ready = r.ready;
    r.rid = aid;
    r.err = ($urandom_range(99) < cfg.err_pct);
    if (!mem.exists(a)) mem[a] = a ^ 32'h5A5A_0000 ^ {16'h0, a[31:16]};
    if (we) begin
      for (int b = 0; b < 4; b++)
        if (be[b]) mem[a][8*b +: 8] = wdata[8*b +: 8];
      r.rdata = $urandom();                 // don't-care on writes; random so leaks show up
    end else begin
      r.rdata = mem[a];
    end
    q.push_back(r);
  endfunction
endclass
