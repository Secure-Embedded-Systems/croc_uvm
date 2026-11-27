// Port-level OBI protocol checker (OBI 1.x A/R channels, no rready).
// Instantiate one on every port of the fabric: the checks are what any manager or
// subordinate must do to work with Croc's obi_xbar / obi_demux / obi_mux, whatever
// the data means. Errors go through UVM, so they fail the test.
//
// Checked every clock cycle after reset:
//   P1  req, gnt, rvalid are never X/Z
//   P2  while req=1 the address phase (addr, we, be, aid, enabled wdata bytes) is not X/Z,
//       and addr[1:0] does not point past the lowest enabled byte (OBI R-9)
//   P3  once req=1 and gnt=0, req stays 1 and the address phase (addr, we, be, aid and,
//       for writes, all of wdata) stays stable until gnt
//   P4  rvalid=1 only when a request was accepted in an EARLIER cycle and has no response
//       yet (no spurious, duplicated or same-cycle responses)
//   P5  responses come back in the order the requests were accepted, with rid = aid
//       (OBI R-6: links are always in order. +OBI_NO_RID_CHECK skips the rid part everywhere,
//       +OBI_NO_RID_CHECK_PORTS=<a,b> only on the named ports)
//   P6  err and rid are not X/Z on a response, and rdata is not X/Z on a read response
//       (also when err=1: the spec only leaves rdata undefined for writes; only a warning
//       inside the ranges in obi_fab_pkg::xok_lo/hi, set from +USER_X_OK_PORTS)
//   P7  no request waits more than TIMEOUT cycles for gnt, and none waits more than
//       TIMEOUT cycles for its response (hang)
//   P8  req and rvalid are driven low (not 1, not X) while reset is asserted
// Plus at the end of the test (fab_env::check_phase): nothing still outstanding.
module obi_fab_checker #(
  parameter string       NAME     = "",   // port name; inside generate loops set 'name' instead
  parameter int unsigned ID_WIDTH = 1
) (
  obi_fab_if bus
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam int unsigned id_width = ID_WIDTH;
  string       name = NAME;        // must match the port name in fab_env_cfg
  int unsigned timeout   = 4000;   // +OBI_TIMEOUT=<cycles>
  bit          rid_check = 1;
  bit          xok_warned;

  typedef struct {
    bit          we;
    bit [7:0]    aid;
    bit [31:0]   addr;
    longint      cycle;
  } pend_t;

  pend_t       pend[$];
  longint      cycle;
  longint      stall_since = -1;
  bit          prev_req, prev_gnt;
  bit [31:0]   prev_addr, prev_wdata;
  bit          prev_we;
  bit [3:0]    prev_be;
  bit [7:0]    prev_aid;
  int unsigned n_req, n_rsp, n_err, max_out;

  initial begin
    string ports;
    #0;   // after the testbench has set 'name'
    if ($test$plusargs("OBI_NO_RID_CHECK")) rid_check = 0;
    // +OBI_NO_RID_CHECK_PORTS=PeriphUart,PeriphGpio: skip the rid check only on these ports
    if ($value$plusargs("OBI_NO_RID_CHECK_PORTS=%s", ports))
      if (in_list(name, ports)) rid_check = 0;
    void'($value$plusargs("OBI_TIMEOUT=%d", timeout));
  end

  function automatic bit in_list(string n, string list);
    string item = "";
    for (int i = 0; i <= list.len(); i++) begin
      if (i == list.len() || list[i] == ",") begin
        if (item == n) return 1;
        item = "";
      end else item = {item, string'(list[i])};
    end
    return 0;
  endfunction

  function automatic bit [7:0] idm(bit [7:0] v);
    return v & ((8'h1 << id_width) - 1);
  endfunction

  function automatic int lowest_be(bit [3:0] be);
    for (int b = 0; b < 4; b++) if (be[b]) return b;
    return 0;
  endfunction

  function automatic bit [31:0] be_mask(bit [3:0] be);
    return {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
  endfunction

  // Each kind of error is reported at most 10 times per port; the rest are counted
  // (an X that sticks would otherwise print every cycle). The test fails either way.
  int unsigned n_by_id[string];
  int unsigned n_suppressed;

  task automatic fail(string id, string msg);
    if (obi_fab_pkg::chk_disabled.exists(name)) return;
    n_err++;
    n_by_id[id]++;
    if (n_by_id[id] > 10) begin
      n_suppressed++;
      if (n_by_id[id] == 11)
        `uvm_info({"OBI_", id}, $sformatf("[%s] more OBI_%s errors on this port will only be counted", name, id), UVM_NONE)
      return;
    end
    `uvm_error({"OBI_", id}, $sformatf("[%s] cycle %0d: %s", name, cycle, msg))
  endtask

  // Sampled on the falling edge, like the rest of the bench: the values there are
  // exactly what the next rising edge sees.
  always @(negedge bus.clk or negedge bus.rst_n) begin
    if (!bus.rst_n) begin
      pend.delete();
      prev_req    = 0;
      stall_since = -1;
      cycle       = 0;
    end else begin
      cycle++;
      // P1
      if ($isunknown({bus.req, bus.gnt, bus.rvalid}))
        fail("X", $sformatf("handshake signal is X/Z: req=%b gnt=%b rvalid=%b",
                            bus.req, bus.gnt, bus.rvalid));

      // P4 / P5 / P6: response first, so a request accepted in this same cycle
      // can never be the one being answered.
      if (bus.rvalid === 1'b1) begin
        n_rsp++;
        if (pend.size() == 0 && $isunknown({bus.err, idm(bus.rid)}))
          fail("RSP_X", "err/rid X/Z in a response");
        if (pend.size() == 0) begin
          fail("RSP_NO_REQ", $sformatf(
               "rvalid=1 but no accepted request is waiting for a response (rid=%0h)%s",
               idm(bus.rid), (bus.req === 1'b1 && bus.gnt === 1'b1) ?
               " -- a response must come at least one cycle after its gnt" : ""));
        end else begin
          // (declared and assigned separately: in a module, a variable declared in a
          // block is static, so an initializer here would run only once, at time 0)
          pend_t p;
          p = pend.pop_front();
          if ($isunknown({bus.err, idm(bus.rid)}))
            fail("RSP_X", $sformatf("err/rid X/Z in the response to %08h", p.addr));
          else if (rid_check && idm(bus.rid) != idm(p.aid))
            fail("RID", $sformatf("response to %s %08h has rid=%0h, expected aid=%0h (responses must be in order and echo aid)",
                 p.we ? "write" : "read", p.addr, idm(bus.rid), idm(p.aid)));
          if (!p.we && $isunknown(bus.rdata)) begin
            if (obi_fab_pkg::x_ok(p.addr)) begin
              if (!xok_warned)
                `uvm_warning("OBI_RDATA_X", $sformatf("[%s] read response to %08h has X/Z rdata (allowed by +USER_X_OK_PORTS, shown once)",
                                                       name, p.addr))
              xok_warned = 1;
            end else
              fail("RDATA_X", $sformatf("read response to %08h has X/Z rdata %08h (if nothing is behind that address, e.g. a ROM smaller than its map entry: fix the module or its map entry, or allow it with X_OK=<port>)",
                                        p.addr, bus.rdata));
          end
        end
      end

      if (bus.req === 1'b1) begin
        // P2
        if ($isunknown({bus.addr, bus.we, bus.be, idm(bus.aid)}))
          fail("REQ_X", $sformatf("address phase X/Z: addr=%08h we=%b be=%b aid=%0h",
                                  bus.addr, bus.we, bus.be, idm(bus.aid)));
        else if (bus.be != 0 && bus.addr[1:0] > lowest_be(bus.be))
          fail("REQ_ALIGN", $sformatf("addr=%08h with be=%b: the address LSBs point past the first enabled byte (OBI R-9)",
                                      bus.addr, bus.be));
        else if (bus.we && $isunknown(bus.wdata & be_mask(bus.be)))
          fail("REQ_X", $sformatf("write data X/Z in enabled bytes: wdata=%08h be=%b",
                                  bus.wdata, bus.be));
      end

      // P3: compare with the previous cycle while that request was still waiting
      if (prev_req && !prev_gnt) begin
        if (bus.req !== 1'b1)
          fail("REQ_DROP", $sformatf("req dropped before gnt (request to %08h)", prev_addr));
        else if (bus.addr !== prev_addr || bus.we !== prev_we || bus.be !== prev_be ||
                 idm(bus.aid) !== idm(prev_aid) ||
                 (prev_we && bus.wdata !== prev_wdata))   // OBI R-3.1.1: be does not relax this
          fail("REQ_UNSTABLE", $sformatf(
               "address phase changed while waiting for gnt: %08h/%b/%b/%08h/%0h -> %08h/%b/%b/%08h/%0h",
               prev_addr, prev_we, prev_be, prev_wdata, idm(prev_aid),
               bus.addr, bus.we, bus.be, bus.wdata, idm(bus.aid)));
      end

      // P7: gnt wait
      if (bus.req === 1'b1 && bus.gnt !== 1'b1) begin
        if (stall_since < 0) stall_since = cycle;
        else if (cycle - stall_since == timeout)
          begin obi_fab_pkg::hang_seen = 1; fail("GNT_TIMEOUT", $sformatf("request to %08h waited %0d cycles for gnt",
                                        bus.addr, timeout)); end
      end else stall_since = -1;

      // accepted request
      if (bus.req === 1'b1 && bus.gnt === 1'b1) begin
        pend_t p;
        p.we = bus.we; p.aid = bus.aid; p.addr = bus.addr; p.cycle = cycle;
        pend.push_back(p);
        n_req++;
        if (pend.size() > max_out) max_out = pend.size();
      end

      // P7: response wait
      if (pend.size() > 0 && cycle - pend[0].cycle == timeout) begin
        obi_fab_pkg::hang_seen = 1;
        fail("RSP_TIMEOUT", $sformatf("no response to %s %08h after %0d cycles (hang)",
                                      pend[0].we ? "write" : "read", pend[0].addr, timeout));
      end

      // published for the env (end-of-test check and summary)
      obi_fab_pkg::chk_pending[name] = pend.size();
      if (pend.size() > 0)
        obi_fab_pkg::chk_oldest[name] = $sformatf("%s %08h accepted at cycle %0d",
                                        pend[0].we ? "write" : "read", pend[0].addr, pend[0].cycle);
      obi_fab_pkg::chk_summary[name] = $sformatf("%6d req %6d rsp  max outstanding %0d%s",
                                                 n_req, n_rsp, max_out,
                                                 n_suppressed ? $sformatf("  (%0d more errors not printed)", n_suppressed) : "");
      obi_fab_pkg::chk_errors[name] = n_err;

      prev_req   = (bus.req === 1'b1);
      prev_gnt   = (bus.gnt === 1'b1);
      prev_addr  = bus.addr;
      prev_we    = bus.we;
      prev_be    = bus.be;
      prev_wdata = bus.wdata;
      prev_aid   = bus.aid;
    end
  end

  // P8 (from the second clock edge on, so drivers have had a chance to start)
  int unsigned seen_clk;
  always @(negedge bus.clk) if (seen_clk < 2) seen_clk++;
  always @(negedge bus.clk)
    if (bus.rst_n === 1'b0 && (bus.req !== 1'b0 || bus.rvalid !== 1'b0) && seen_clk > 1)
      fail("RESET", $sformatf("req=%b rvalid=%b while reset is asserted (OBI R-2: must be driven low)",
                              bus.req, bus.rvalid));


  // Register in the package at time 0 (after the testbench has set 'name').
  initial begin
    #0;
    if (name == "") name = $sformatf("%m");
    obi_fab_pkg::chk_pending[name] = 0;
    obi_fab_pkg::chk_summary[name] = "     0 req      0 rsp";
    obi_fab_pkg::chk_errors[name]  = 0;
  end
endmodule
