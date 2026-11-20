// Passive monitor for one port: reports every accepted request (req && gnt) and
// every response (rvalid) to the scoreboards of the interconnects the port belongs to.
class fab_monitor extends uvm_component;
  `uvm_component_utils(fab_monitor)

  virtual obi_fab_if vif;
  int unsigned       port;
  fab_scoreboard     sbs[$];
  uvm_analysis_port #(fab_ev) ap;
  longint            cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    wait (vif.rst_n === 1'b1);
    forever begin
      @(negedge vif.clk);     // = what the next rising edge sees
      cycle++;
      if (vif.rvalid === 1'b1) begin
        fab_ev e = fab_ev::type_id::create("rsp");
        e.port   = port;
        e.is_rsp = 1;
        e.cycle  = cycle;
        e.rdata  = vif.rdata;
        e.rid    = vif.rid;
        e.err    = vif.err;
        publish(e);
      end
      if (vif.req === 1'b1 && vif.gnt === 1'b1) begin
        fab_ev e = fab_ev::type_id::create("req");
        e.port  = port;
        e.cycle = cycle;
        e.addr  = vif.addr;
        e.we    = vif.we;
        e.be    = vif.be;
        e.wdata = vif.wdata;
        e.aid   = vif.aid;
        publish(e);
      end
    end
  endtask

  function void publish(fab_ev e);
    foreach (sbs[i]) sbs[i].push(e);
    ap.write(e);
  endfunction
endclass
