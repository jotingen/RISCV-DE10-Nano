package wishbone_pkg;

  // CPU DDR3 window: DDR3_BYTES at DDR3_BASE, mapped by the ddr3 bridge to HPS
  // 0x2000_0000-0x3EFF_FFFF. The top 16 MiB of the 1 GiB HPS DDR3 stays with
  // the parked ARM U-Boot. Offsets into the window are DDR3_ADDR_W bits.
  localparam logic [31:0] DDR3_BASE   = 32'h1000_0000;
  localparam logic [31:0] DDR3_BYTES  = 32'h1F00_0000;
  localparam int          DDR3_ADDR_W = 29;

  typedef struct packed {
    logic             Cyc;
    logic             Stb;
    logic             We;
    logic [31:0]      Adr;
    logic  [3:0]      Sel;
    logic [31:0]      Data;
    logic             Tga;
    logic             Tgd;
    logic  [3:0]      Tgc;
  } bus_req_t;


  typedef struct packed {
    logic             Stall;
    logic             Ack;
    logic             Err;
    logic             Rty;
    logic [31:0]      Data;
    logic             Tga;
    logic             Tgd;
    logic  [3:0]      Tgc;
  } bus_rsp_t;

  typedef struct packed {
    logic             Cyc;
    logic             Stb;
    logic             We;
    logic [31:0]      Adr;
    logic  [3:0]      Sel;
    logic [127:0]     Data;
    logic             Tga;
    logic             Tgd;
    logic  [3:0]      Tgc;
  } dst_req_t;


  typedef struct packed {
    logic             Stall;
    logic             Ack;
    logic             Err;
    logic             Rty;
    logic [127:0]     Data;
    logic             Tga;
    logic             Tgd;
    logic  [3:0]      Tgc;
  } dst_rsp_t;

endpackage
