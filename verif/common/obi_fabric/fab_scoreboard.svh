// ---------------------------------------------------------------------------
// One scoreboard per interconnect. For every request a manager gets accepted it
// predicts the subordinate port it must appear on (from the address map and the
// connectivity matrix) and the ID it must carry there, then checks:
//   S1  it appears on that port, and only there (routing / address decode)
//   S2  addr, we, be and the enabled wdata bytes arrive unchanged (data integrity)
//   S3  aid arrives as {manager idx, aid} through a mux, unchanged through a demux
//   S4  the subordinate's response (rdata, err, rid) reaches the issuing manager
//       unchanged, and in the order that manager issued its requests
//   S5  error subordinates and disabled paths answer err = 1
//   S6  nothing gets stuck (watchdog) and nothing is left over at the end
// It also counts reads/writes/errors per manager -> subordinate path.
// ---------------------------------------------------------------------------
class fab_rec;
  int unsigned m;              // manager port (fabric-local index)
  int          s;              // predicted subordinate port (fabric-local index)
  bit [31:0]   addr, wdata;
  bit          we;
  bit [ 3:0]   be;
  bit [ 7:0]   aid, sbr_aid;
  longint      t_req, t_sbr;
  bit          internal;       // disabled path: the xbar's internal error subordinate answers
  bit          at_sbr, sbr_rsp, dummy, reported;
  bit [31:0]   rdata;
  bit [ 7:0]   rid;
  bit          err;

  function string str();
    return $sformatf("%s %08h be=%b%s aid=%0h", we ? "write" : "read", addr, be,
                     we ? $sformatf(" wdata=%08h", wdata) : "", aid);
  endfunction
endclass

class fab_scoreboard extends uvm_component;
  `uvm_component_utils(fab_scoreboard)

  fab_fabric_cfg     f;
  fab_env_cfg        ecfg;
  virtual obi_fab_if clk_vif;
  int                mgr_of_port[int];
  int                sbr_of_port[int];
  int unsigned       timeout = 4000;
  bit                rid_check = 1;

  fab_ev  evq[$];
  fab_rec exp_sbr[int][$];   // must still appear at subordinate s
  fab_rec sbr_out[int][$];   // appeared at s, waiting for its response
  fab_rec mgr_out[int][$];   // issued by m, waiting for the response at m
  longint cycle;

  // coverage: [m][s] counts
  int unsigned n_rd[int][int], n_wr[int][int], n_err[int][int];
  longint      lat_sum[int][int];
  int unsigned lat_max[int][int];
  int unsigned n_errors;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void setup(fab_fabric_cfg f, fab_env_cfg ecfg);
    this.f    = f;
    this.ecfg = ecfg;
    foreach (f.mgr_ports[i]) mgr_of_port[f.mgr_ports[i]] = i;
    foreach (f.sbr_ports[i]) sbr_of_port[f.sbr_ports[i]] = i;
    clk_vif = ecfg.ports[f.mgr_ports[0]].vif;
    if (f.id_grow)
      foreach (f.sbr_ports[j])
        if (ecfg.ports[f.sbr_ports[j]].id_width < f.mgr_id_width + $clog2(f.n_mgr() > 1 ? f.n_mgr() : 2))
          `uvm_fatal(f.name, $sformatf("%s has %0d ID bits, fewer than the %0d manager ID bits + %0d index bits obi_mux needs to prepend the manager index; obi_mux then passes aid through and this bench's prediction does not apply",
                     ecfg.ports[f.sbr_ports[j]].name, ecfg.ports[f.sbr_ports[j]].id_width,
                     f.mgr_id_width, $clog2(f.n_mgr() > 1 ? f.n_mgr() : 2)))
    // rid_check stays on: the scoreboard compares the rid the manager receives with the
    // rid the subordinate sent, which is the interconnect's job whatever the subordinate does.
    void'($value$plusargs("OBI_TIMEOUT=%d", timeout));
  endfunction

  // --- helpers -------------------------------------------------------------
  function string mname(int m); return ecfg.ports[f.mgr_ports[m]].name; endfunction
  function string sname(int s); return ecfg.ports[f.sbr_ports[s]].name; endfunction
  function bit [7:0] mmask(int m);
    return (8'h1 << ecfg.ports[f.mgr_ports[m]].id_width) - 1;
  endfunction
  function bit [7:0] smask(int s);
    return (8'h1 << ecfg.ports[f.sbr_ports[s]].id_width) - 1;
  endfunction
  function bit [31:0] bemask(bit [3:0] be);
    return {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
  endfunction

  function void err(string id, string msg);
    n_errors++;
    if (id == "STUCK") hang_seen = 1;
    `uvm_error({f.name, "_", id}, $sformatf("cycle %0d: %s", cycle, msg))
  endfunction

  // Called by monitors in the cycle they see something.
  function void push(fab_ev ev);
    evq.push_back(ev);
  endfunction

  // --- main loop: process one cycle's events in causal order --------------
  task run_phase(uvm_phase phase);
    wait (clk_vif.rst_n === 1'b1);
    forever begin
      @(posedge clk_vif.clk);   // monitors report at the falling edge before
      cycle++;
      for (int pass = 0; pass < 4; pass++)
        foreach (evq[i]) begin
          fab_ev e = evq[i];
          bit    is_m = mgr_of_port.exists(e.port);
          if (pass == 0 && is_m && !e.is_rsp)  mgr_req(mgr_of_port[e.port], e);
          if (pass == 1 && !is_m && !e.is_rsp) sbr_req(sbr_of_port[e.port], e);
          if (pass == 2 && !is_m && e.is_rsp)  sbr_rsp(sbr_of_port[e.port], e);
          if (pass == 3 && is_m && e.is_rsp)   mgr_rsp(mgr_of_port[e.port], e);
        end
      evq.delete();
      watchdog();
    end
  endtask

  function void mgr_req(int m, fab_ev e);
    fab_rec r = new();
    r.m     = m;
    r.addr  = e.addr;
    r.we    = e.we;
    r.be    = e.be;
    r.wdata = e.wdata;
    r.aid   = e.aid & mmask(m);
    r.t_req = cycle;
    r.s     = f.route(e.addr);
    if (r.s < 0) r.s = 0;    // addr_decode without default: index 0
    r.sbr_aid = f.id_grow ? ((m << f.mgr_id_width) | r.aid) : r.aid;
    r.sbr_aid &= smask(r.s);
    mgr_out[m].push_back(r);
    if (!f.connected(m, r.s)) begin
      r.internal = 1;
      r.sbr_rsp  = 1;
      r.err      = 1;
      r.rdata    = 32'hBADCAB1E;
      r.rid      = r.aid;
    end else begin
      exp_sbr[r.s].push_back(r);
    end
    `uvm_info(f.name, $sformatf("%s issues %s -> %s", mname(m), r.str(),
              r.internal ? "disabled path" : sname(r.s)), UVM_HIGH)
  endfunction

  function bit fields_match(fab_rec r, fab_ev e);
    return r.addr == e.addr && r.we == e.we && r.be == e.be &&
           (!r.we || (r.wdata & bemask(r.be)) == (e.wdata & bemask(r.be)));
  endfunction

  function void sbr_req(int s, fab_ev e);
    bit [7:0] aid = e.aid & smask(s);
    int       hit = -1;
    fab_rec   r;
    // S1/S3: oldest outstanding request for this port with this ID
    foreach (exp_sbr[s][i])
      if (exp_sbr[s][i].sbr_aid == aid && (f.id_grow || fields_match(exp_sbr[s][i], e))) begin
        hit = i;
        break;
      end
    if (hit < 0 && !f.id_grow && exp_sbr[s].size() > 0) hit = 0;
    if (hit >= 0) begin
      r = exp_sbr[s][hit];
      exp_sbr[s].delete(hit);
      // S2
      if (!fields_match(r, e))
        err("DATA", $sformatf("%s -> %s: request changed on the way: sent %s, arrived %s %08h be=%b wdata=%08h",
            mname(r.m), sname(s), r.str(), e.we ? "write" : "read", e.addr, e.be, e.wdata));
    end else begin
      // Not expected here. Find out what went wrong for a useful message.
      foreach (exp_sbr[t]) begin
        foreach (exp_sbr[t][i])
          if (fields_match(exp_sbr[t][i], e) && t != s) begin
            r = exp_sbr[t][i];
            exp_sbr[t].delete(i);
            err("ROUTE", $sformatf("%s's %s went to %s, but its address decodes to %s",
                mname(r.m), r.str(), sname(s), sname(t)));
            break;
          end
        if (r != null) break;
      end
      if (r == null)
        foreach (exp_sbr[s][i])
          if (fields_match(exp_sbr[s][i], e)) begin
            r = exp_sbr[s][i];
            exp_sbr[s].delete(i);
            err("AID", $sformatf("%s's %s reached %s with aid=%0h, expected %0h",
                mname(r.m), r.str(), sname(s), aid, r.sbr_aid));
            break;
          end
      if (r == null) begin
        r = new();
        r.dummy = 1;
        r.addr  = e.addr;
        r.we    = e.we;
        err("GHOST", $sformatf("%s received %s %08h be=%b aid=%0h that no manager is waiting for",
            sname(s), e.we ? "write" : "read", e.addr, e.be, aid));
      end
    end
    r.at_sbr  = 1;
    r.t_sbr   = cycle;
    r.sbr_aid = aid;
    sbr_out[s].push_back(r);
  endfunction

  function void sbr_rsp(int s, fab_ev e);
    fab_rec r;
    if (sbr_out[s].size() == 0) begin
      err("SBR_EXTRA", $sformatf("%s sent a response with nothing outstanding", sname(s)));
      return;
    end
    r = sbr_out[s].pop_front();
    r.sbr_rsp = 1;
    r.rdata   = e.rdata;
    r.rid     = e.rid;
    r.err     = e.err;
    if (f.is_err(s) && !e.err)
      err("ERR_SBR", $sformatf("error subordinate %s answered %s without err", sname(s), r.str()));
  endfunction

  function void mgr_rsp(int m, fab_ev e);
    fab_rec r;
    if (mgr_out[m].size() == 0) begin
      err("MGR_EXTRA", $sformatf("%s got a response (rdata=%08h err=%b) with nothing outstanding",
          mname(m), e.rdata, e.err));
      return;
    end
    r = mgr_out[m].pop_front();
    if (!r.sbr_rsp) begin
      err("ORDER", $sformatf("%s got a response for its %s before %s %s (rdata=%08h err=%b): a response was routed to the wrong manager or out of order",
          mname(m), r.str(), sname(r.s), r.at_sbr ? "answered it" : "even received it",
          e.rdata, e.err));
      // drop the request from wherever it is waiting so the rest of the run stays readable
      foreach (exp_sbr[t]) foreach (exp_sbr[t][i]) if (exp_sbr[t][i] == r) begin exp_sbr[t].delete(i); break; end
      foreach (sbr_out[t]) foreach (sbr_out[t][i]) if (sbr_out[t][i] == r) begin sbr_out[t][i].dummy = 1; break; end
      return;
    end
    // S4 / S5
    // rdata is compared on writes too: OBI leaves it undefined for writes, but Croc's
    // interconnect is pure wiring on the R channel, so it must still pass through unchanged.
    if (e.err !== r.err || e.rdata !== r.rdata)
      err("RSP_DATA", $sformatf("%s's %s: %s answered rdata=%08h err=%b, manager received rdata=%08h err=%b",
          mname(m), r.str(), r.internal ? "disabled path" : sname(r.s), r.rdata, r.err, e.rdata, e.err));
    if (rid_check && (e.rid & mmask(m)) != (r.rid & mmask(m)))
      err("RID", $sformatf("%s's %s: %s answered rid=%0h, manager received rid=%0h",
          mname(m), r.str(), r.internal ? "disabled path" : sname(r.s), r.rid & mmask(m), e.rid & mmask(m)));
    if (r.internal && !e.err)
      err("CONN", $sformatf("%s's %s goes over a disabled path but did not get err", mname(m), r.str()));
    // coverage
    if (r.we) n_wr[m][r.internal ? -1 : r.s]++; else n_rd[m][r.internal ? -1 : r.s]++;
    if (e.err) n_err[m][r.internal ? -1 : r.s]++;
    lat_sum[m][r.s] += cycle - r.t_req;
    if (!lat_max[m].exists(r.s) || cycle - r.t_req > lat_max[m][r.s]) lat_max[m][r.s] = cycle - r.t_req;
  endfunction

  // S6
  function void watchdog();
    foreach (exp_sbr[s]) if (exp_sbr[s].size() > 0) begin
      fab_rec r = exp_sbr[s][0];
      if (!r.reported && cycle - r.t_req > timeout) begin
        r.reported = 1;
        err("STUCK", $sformatf("%s's %s has not reached %s after %0d cycles",
            mname(r.m), r.str(), sname(s), timeout));
      end
    end
    foreach (sbr_out[s]) if (sbr_out[s].size() > 0) begin
      fab_rec r = sbr_out[s][0];
      if (!r.reported && cycle - r.t_sbr > timeout) begin
        r.reported = 1;
        err("STUCK", $sformatf("%s has not answered %s after %0d cycles", sname(s), r.str(), timeout));
      end
    end
    foreach (mgr_out[m]) if (mgr_out[m].size() > 0) begin
      fab_rec r = mgr_out[m][0];
      if (!r.reported && r.sbr_rsp && cycle - r.t_req > timeout) begin
        r.reported = 1;
        err("STUCK", $sformatf("the response to %s's %s never came back", mname(m), r.str()));
      end
    end
  endfunction

  function bit idle();
    foreach (exp_sbr[s]) if (exp_sbr[s].size()) return 0;
    foreach (sbr_out[s]) foreach (sbr_out[s][i]) if (!sbr_out[s][i].dummy) return 0;
    foreach (mgr_out[m]) if (mgr_out[m].size()) return 0;
    return 1;
  endfunction

  function int unsigned hits(int m, int s, bit we);
    if (we) return (n_wr.exists(m) && n_wr[m].exists(s)) ? n_wr[m][s] : 0;
    return (n_rd.exists(m) && n_rd[m].exists(s)) ? n_rd[m][s] : 0;
  endfunction

  function void check_phase(uvm_phase phase);
    foreach (exp_sbr[s]) foreach (exp_sbr[s][i])
      err("LEFT", $sformatf("%s's %s never reached %s", mname(exp_sbr[s][i].m), exp_sbr[s][i].str(), sname(s)));
    foreach (sbr_out[s]) foreach (sbr_out[s][i]) if (!sbr_out[s][i].dummy)
      err("LEFT", $sformatf("%s never answered %s", sname(s), sbr_out[s][i].str()));
    foreach (mgr_out[m]) foreach (mgr_out[m][i])
      if (mgr_out[m][i].sbr_rsp)
        err("LEFT", $sformatf("the response to %s's %s never reached it", mname(m), mgr_out[m][i].str()));
  endfunction

  function string cell_str(int m, int s);
    string c = $sformatf("%0d/%0d", hits(m, s, 0), hits(m, s, 1));
    if (n_err.exists(m) && n_err[m].exists(s)) c = {c, $sformatf(" [%0d]", n_err[m][s])};
    return c;
  endfunction

  function void report_phase(uvm_phase phase);
    string s = $sformatf("%s paths exercised (reads/writes [errors]):\n%-18s", f.name, "manager \\ sbr");
    for (int j = 0; j < f.n_sbr(); j++) s = {s, $sformatf(" %14s", sname(j))};
    s = {s, $sformatf(" %14s\n", "disabled path")};
    for (int i = 0; i < f.n_mgr(); i++) begin
      s = {s, $sformatf("%-18s", mname(i))};
      for (int j = 0; j < f.n_sbr(); j++) s = {s, $sformatf(" %14s", cell_str(i, j))};
      s = {s, $sformatf(" %14s\n", cell_str(i, -1))};
    end
    `uvm_info(f.name, s, UVM_LOW)
  endfunction
endclass
