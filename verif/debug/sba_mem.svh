// OBI subordinate on the debug module's system-bus master port: a sparse byte memory
// with random grant/response delays. Addresses at or above ERR_BASE answer with err=1.
// Unwritten bytes read as a fixed pattern so reads are predictable.
class sba_mem extends uvm_component;
  `uvm_component_utils(sba_mem)

  localparam bit [31:0] ERR_BASE = 32'hF000_0000;

  virtual sba_if vif;
  bit [7:0]      mem[bit [31:0]];
  int unsigned   max_gnt_delay = 3, max_rsp_delay = 3;
  int unsigned   n_reads, n_writes, n_errs;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function bit [7:0] byte_at(bit [31:0] a);
    return mem.exists(a) ? mem[a] : (a[7:0] ^ 8'hA5);
  endfunction

  function bit [31:0] word_at(bit [31:0] a);
    a[1:0] = 0;
    return {byte_at(a + 3), byte_at(a + 2), byte_at(a + 1), byte_at(a)};
  endfunction

  task run_phase(uvm_phase phase);
    vif.gnt    <= 1'b0;
    vif.rvalid <= 1'b0;
    vif.rdata  <= '0;
    vif.err    <= 1'b0;
    forever begin
      bit [31:0] a, wd, rd;
      bit        we, e;
      bit [3:0]  be;
      @(posedge vif.clk);
      if (vif.req !== 1'b1 || vif.rst_n !== 1'b1) continue;
      repeat ($urandom_range(0, max_gnt_delay)) @(posedge vif.clk);
      #1;
      vif.gnt <= 1'b1;
      @(posedge vif.clk);                       // request accepted at this edge
      a = vif.addr; we = vif.we; be = vif.be; wd = vif.wdata;
      #1;
      vif.gnt <= 1'b0;
      e = (a >= ERR_BASE);
      rd = 32'hDEAD_BEEF;
      if (!e) begin
        if (we) begin
          for (int i = 0; i < 4; i++) if (be[i]) mem[{a[31:2], 2'b00} + i] = wd[8*i +: 8];
          n_writes++;
        end else begin
          rd = word_at(a);
          n_reads++;
        end
      end else n_errs++;
      repeat ($urandom_range(0, max_rsp_delay)) @(posedge vif.clk);
      vif.rvalid <= 1'b1;
      vif.rdata  <= rd;
      vif.err    <= e;
      @(posedge vif.clk);
      #1;
      vif.rvalid <= 1'b0;
      vif.err    <= 1'b0;
    end
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("SBA_MEM", $sformatf("%0d reads, %0d writes, %0d error responses", n_reads, n_writes, n_errs), UVM_LOW)
  endfunction
endclass

// Publishes every completed system-bus transaction as an obi_item.
class sba_monitor extends uvm_monitor;
  `uvm_component_utils(sba_monitor)
  virtual sba_if vif;
  uvm_analysis_port #(obi_item) ap;
  obi_item         pending[$];
  longint unsigned cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(vif.mon_cb);
      cycle++;
      if (vif.rst_n !== 1'b1) begin pending.delete(); continue; end
      if (vif.mon_cb.rvalid) begin
        if (pending.size() == 0) `uvm_error("SBA_MON", "rvalid without an outstanding request")
        else begin
          obi_item it = pending.pop_front();
          it.rdata = vif.mon_cb.rdata;
          it.err   = vif.mon_cb.err;
          it.r_cycle = cycle;
          `uvm_info("SBA_MON", it.convert2string(), UVM_HIGH)
          ap.write(it);
        end
      end
      if (vif.mon_cb.req && vif.mon_cb.gnt) begin
        obi_item it = obi_item::type_id::create("it");
        it.we = vif.mon_cb.we;  it.addr = vif.mon_cb.addr;  it.be = vif.mon_cb.be;
        it.wdata = vif.mon_cb.wdata;  it.a_cycle = cycle;
        pending.push_back(it);
      end
    end
  endtask
endclass
