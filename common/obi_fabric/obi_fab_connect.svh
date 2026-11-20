// Wiring between the bench interfaces and Croc-style OBI request/response structs
// (fields req, a.{addr,we,be,wdata,aid,a_optional}, gnt, rvalid, r.{rdata,rid,err,r_optional}).
// IFC is the obi_fab_if that is monitored, DRV the obi_fab_drv_if the bench drives.

// Monitor side, common to all three
`define OBI_FAB_WATCH(IFC, REQ, RSP)           \
  assign IFC.req          = REQ.req;            \
  assign IFC.addr         = REQ.a.addr;         \
  assign IFC.we           = REQ.a.we;           \
  assign IFC.be           = REQ.a.be;           \
  assign IFC.wdata        = REQ.a.wdata;        \
  assign IFC.aid          = 8'(REQ.a.aid);      \
  assign IFC.gnt          = RSP.gnt;            \
  assign IFC.rvalid       = RSP.rvalid;         \
  assign IFC.rdata        = RSP.r.rdata;        \
  assign IFC.rid          = 8'(RSP.r.rid);      \
  assign IFC.err          = RSP.r.err;

// The bench is the MANAGER: DRV drives the request struct.
`define OBI_FAB_AS_MGR(IFC, DRV, REQ, RSP)     \
  assign REQ.req          = DRV.req;            \
  assign REQ.a.addr       = DRV.addr;           \
  assign REQ.a.we         = DRV.we;             \
  assign REQ.a.be         = DRV.be;             \
  assign REQ.a.wdata      = DRV.wdata;          \
  assign REQ.a.aid        = DRV.aid;            \
  assign REQ.a.a_optional = '0;                 \
  `OBI_FAB_WATCH(IFC, REQ, RSP)

// The bench is the SUBORDINATE: DRV drives the response struct.
`define OBI_FAB_AS_SBR(IFC, DRV, REQ, RSP)     \
  assign RSP.gnt          = DRV.gnt;            \
  assign RSP.rvalid       = DRV.rvalid;         \
  assign RSP.r.rdata      = DRV.rdata;          \
  assign RSP.r.rid        = DRV.rid;            \
  assign RSP.r.err        = DRV.err;            \
  assign RSP.r.r_optional = '0;                 \
  `OBI_FAB_WATCH(IFC, REQ, RSP)

// PASSIVE probe on a connection between two pieces of RTL.
`define OBI_FAB_PROBE(IFC, REQ, RSP)           \
  `OBI_FAB_WATCH(IFC, REQ, RSP)
