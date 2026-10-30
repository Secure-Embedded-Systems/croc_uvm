// Connects an obi_if to Croc's OBI request/response structs.
// IFC: obi_if instance, REQ/RSP: struct signals, IDW: DUT ID width (constant).
`ifndef OBI_CONNECT_SVH
`define OBI_CONNECT_SVH
`define OBI_CONNECT(IFC, REQ, RSP, IDW) \
  assign REQ.req          = IFC.req;                \
  assign REQ.a.addr       = IFC.addr;               \
  assign REQ.a.we         = IFC.we;                 \
  assign REQ.a.be         = IFC.be;                 \
  assign REQ.a.wdata      = IFC.wdata;              \
  assign REQ.a.aid        = IFC.aid[IDW-1:0];       \
  assign REQ.a.a_optional = '0;                     \
  assign IFC.gnt          = RSP.gnt;                \
  assign IFC.rvalid       = RSP.rvalid;             \
  assign IFC.rdata        = RSP.r.rdata;            \
  assign IFC.rid          = 8'(RSP.r.rid);          \
  assign IFC.err          = RSP.r.err;
`endif
