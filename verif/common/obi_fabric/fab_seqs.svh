// Random traffic over a list of address windows.
class fab_rand_seq extends uvm_sequence #(fab_item);
  `uvm_object_utils(fab_rand_seq)

  int unsigned n        = 200;
  fab_region_t regions[$];
  int unsigned wr_pct   = 50;
  int unsigned idle_max = 3;
  int unsigned id_width = 1;

  // Byte enables: mostly what a 32-bit core produces (word, half-words, bytes), plus
  // any value at all (Croc uses BeFull=1, OBI R-8: be may be 0 or non-contiguous).
  static function bit [3:0] pick_be();
    case ($urandom_range(11))
      0, 1, 2: return 4'b1111;
      3:       return 4'b0011;
      4:       return 4'b1100;
      5:       return 4'b0001;
      6:       return 4'b0010;
      7:       return 4'b0100;
      8:       return 4'b1000;
      default: return 4'($urandom());
    endcase
  endfunction

  // Byte address inside the word, anywhere up to the lowest enabled byte (OBI R-9).
  static function bit [1:0] pick_lsb(bit [3:0] be);
    int lowest = 0;
    if (be == 0 || $urandom_range(1)) return 2'b00;
    for (int b = 3; b >= 0; b--) if (be[b]) lowest = b;
    return 2'($urandom_range(lowest));
  endfunction

  function new(string name = "fab_rand_seq");
    super.new(name);
  endfunction

  static function bit [31:0] pick_addr(fab_region_t r);
    bit [32:0] lo = r.lo;
    bit [32:0] hi = r.hi;
    bit [32:0] words = (hi - lo) >> 2;
    case ($urandom_range(3))
      0:       return lo[31:0] & ~32'h3;
      1:       return (hi[31:0] - 4) & ~32'h3;
      default: return (lo + (({$urandom(), $urandom()} % words) << 2)) & ~33'h3;
    endcase
  endfunction

  task body();
    if (regions.size() == 0) `uvm_fatal("SEQ", "no address windows to send traffic to")
    repeat (n) begin
      fab_item it = fab_item::type_id::create("it");
      fab_region_t r = regions[$urandom_range(regions.size() - 1)];
      start_item(it);
      it.addr  = pick_addr(r);
      it.we    = ($urandom_range(99) < wr_pct);
      it.be    = pick_be();
      it.addr[1:0] = pick_lsb(it.be);
      it.wdata = $urandom();
      it.aid   = $urandom() & ((8'h1 << id_width) - 1);
      it.idle  = $urandom_range(idle_max);
      finish_item(it);
    end
  endtask
endclass

// Sends a given list of items, in order.
class fab_list_seq extends uvm_sequence #(fab_item);
  `uvm_object_utils(fab_list_seq)

  fab_item items[$];

  function new(string name = "fab_list_seq");
    super.new(name);
  endfunction

  task body();
    foreach (items[i]) begin
      start_item(items[i]);
      finish_item(items[i]);
    end
  endtask
endclass
