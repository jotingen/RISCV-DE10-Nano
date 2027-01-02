import wishbone_pkg::*;

module top (

//////////// CLOCK //////////
input  logic           FPGA_CLK1_50,
input  logic           FPGA_CLK2_50,
input  logic           FPGA_CLK3_50,

//////////// LED //////////
output logic  [7:0]    LED,

//////////// HPS //////////
output logic [14:0]    HPS_DDR3_ADDR,
output logic  [2:0]    HPS_DDR3_BA,
output logic           HPS_DDR3_CAS_N,
output logic           HPS_DDR3_CKE,
output logic           HPS_DDR3_CK_N,
output logic           HPS_DDR3_CK_P,
output logic           HPS_DDR3_CS_N,
output logic  [3:0]    HPS_DDR3_DM,
inout  wire  [31:0]    HPS_DDR3_DQ,
inout  wire   [3:0]    HPS_DDR3_DQS_N,
inout  wire   [3:0]    HPS_DDR3_DQS_P,
output logic           HPS_DDR3_ODT,
output logic           HPS_DDR3_RAS_N,
output logic           HPS_DDR3_RESET_N,
input  logic           HPS_DDR3_RZQ,
output logic           HPS_DDR3_WE_N,
`ifndef SIM
inout wire            HPS_SD_CMD,
inout wire            HPS_SD_CLK,
inout wire [3:0]      HPS_SD_DAT,
// HPS UART0 pins (the USB-UART console), lent to the FPGA after boot.
inout wire            HPS_UART_RX,
inout wire            HPS_UART_TX,
// External W5500 on FPGA GPIO_0 (JP1); not the onboard HPS RJ45.
output logic          W5500_SCK,
output logic          W5500_MOSI,
input  logic          W5500_MISO,
output logic          W5500_CS_N,
input  logic          W5500_INT_N,
output logic          W5500_RESET_N,
`endif

//////////// KEY //////////
input  logic  [1:0]    KEY,

//////////// SW //////////
input  logic  [3:0]    SW,

//////////// ADC //////////
output logic           ADC_CONVST,
output logic           ADC_SCK,
output logic           ADC_SDI,
input  logic           ADC_SDO,

//////////// HDMI //////////
inout  wire            HDMI_I2C_SCL,
inout  wire            HDMI_I2C_SDA,
inout  wire            HDMI_I2S,
inout  wire            HDMI_LRCLK,
inout  wire            HDMI_MCLK,
inout  wire            HDMI_SCLK,
output logic           HDMI_TX_CLK,
output logic           HDMI_TX_DE,
output logic  [23:0]   HDMI_TX_D,
output logic           HDMI_TX_HS,
input  logic           HDMI_TX_INT,
output logic           HDMI_TX_VS

`ifdef RISCV_FORMAL
  ,
  output logic   [5:0]       rvfi_valid,
  output logic   [5:0][63:0] rvfi_order,
  output logic   [5:0][31:0] rvfi_insn,
  output logic   [5:0]       rvfi_trap,
  output logic   [5:0]       rvfi_halt,
  output logic   [5:0]       rvfi_intr,
  output logic   [5:0][ 1:0] rvfi_mode,
  output logic   [5:0][ 4:0] rvfi_rs1_addr,
  output logic   [5:0][ 4:0] rvfi_rs2_addr,
  output logic   [5:0][31:0] rvfi_rs1_rdata,
  output logic   [5:0][31:0] rvfi_rs2_rdata,
  output logic   [5:0][ 4:0] rvfi_rd_addr,
  output logic   [5:0][31:0] rvfi_rd_wdata,
  output logic   [5:0][31:0] rvfi_pc_rdata,
  output logic   [5:0][31:0] rvfi_pc_wdata,
  output logic   [5:0][31:0] rvfi_mem_addr,
  output logic   [5:0][ 3:0] rvfi_mem_rmask,
  output logic   [5:0][ 3:0] rvfi_mem_wmask,
  output logic   [5:0][31:0] rvfi_mem_rdata,
  output logic   [5:0][31:0] rvfi_mem_wdata,

  output logic   [5:0][63:0] rvfi_csr_mcycle_rmask,
  output logic   [5:0][63:0] rvfi_csr_mcycle_wmask,
  output logic   [5:0][63:0] rvfi_csr_mcycle_rdata,
  output logic   [5:0][63:0] rvfi_csr_mcycle_wdata,

  output logic   [5:0][63:0] rvfi_csr_minstret_rmask,
  output logic   [5:0][63:0] rvfi_csr_minstret_wmask,
  output logic   [5:0][63:0] rvfi_csr_minstret_rdata,
  output logic   [5:0][63:0] rvfi_csr_minstret_wdata,
  output logic clk,
  output logic rst
`endif

`ifdef SIM
  ,
  input  logic         DDR3_CLK,  //100MHz
  input  logic         ddr3_avl_waitrequest,       
  output logic [25:0]  ddr3_avl_addr,        
  input  logic         ddr3_avl_rdata_valid, 
  input  logic [127:0] ddr3_avl_rdata,       
  output logic [127:0] ddr3_avl_wdata,       
  output logic         ddr3_avl_read_req,    
  output logic         ddr3_avl_write_req,   
  output logic [8:0]   ddr3_avl_size,
  // Onboard microSD (on the board it is borrowed from the HPS through LoanIO).
  output logic         SD_CLK,
  output logic         SD_CMD_OUT,
  output logic         SD_CMD_OE,
  input  logic         SD_CMD_IN,
  output logic [3:0]   SD_DAT_OUT,
  output logic [3:0]   SD_DAT_OE,
  input  logic [3:0]   SD_DAT_IN,
  // Console byte stream (the JTAG UART on the board).
  output logic         sim_console_tx_valid,
  output logic [7:0]   sim_console_tx_data,
  input  logic         sim_console_rx_valid,
  input  logic [7:0]   sim_console_rx_data,
  output logic         sim_console_rx_ready
`endif
`ifdef SOC_RUNNER
  , output logic        sim_frame_start
  , output logic        sim_vblank
  , output logic [31:0] sim_display_front
  , output logic [2:0]  sim_display_ctrl
  , output logic [9:0]  sim_display_width
  , output logic [9:0]  sim_display_height
  , output logic [15:0] sim_display_stride
  , output logic [23:0] sim_display_border
  , input  logic        sim_profile_enable
  , output bit   [63:0] sim_profile [355]
  , output logic [7:0]  sim_marker
  , output logic [31:0] sim_gametic
  , output logic [31:0] sim_last_pc
  , output logic [31:0] sim_next_pc
  , output logic [31:0] sim_params [15]
`endif
);

`ifndef RISCV_FORMAL
  logic clk;
  logic rst;
`endif

wishbone_pkg::bus_req_t riscv_mmc_inst;
wishbone_pkg::bus_rsp_t mmc_riscv_inst;

wishbone_pkg::bus_req_t mmc_mem_inst;
wishbone_pkg::bus_rsp_t mem_mmc_inst;

wishbone_pkg::bus_req_t mmc_ddr3_inst;
wishbone_pkg::bus_rsp_t ddr3_mmc_inst;

wishbone_pkg::bus_req_t mmc_ddr3cntl_inst;

wishbone_pkg::bus_req_t mmc_led_inst;

wishbone_pkg::bus_req_t mmc_keys_inst;

wishbone_pkg::bus_req_t mmc_uart_inst;

wishbone_pkg::bus_req_t mmc_display_data;
wishbone_pkg::bus_rsp_t display_mmc_data;

wishbone_pkg::bus_req_t mmc_sdcard_inst;

wishbone_pkg::bus_req_t mmc_debug_inst;
wishbone_pkg::bus_rsp_t debug_mmc_inst;

wishbone_pkg::bus_req_t riscv_mmc_data;
wishbone_pkg::bus_rsp_t mmc_riscv_data;

wishbone_pkg::bus_req_t mmc_mem_data;
wishbone_pkg::bus_rsp_t mem_mmc_data;

wishbone_pkg::bus_req_t mmc_ddr3_data;
wishbone_pkg::bus_rsp_t ddr3_mmc_data;

wishbone_pkg::bus_req_t mmc_ddr3cntl_data;
wishbone_pkg::bus_rsp_t ddr3cntl_mmc_data;

wishbone_pkg::bus_req_t mmc_led_data;
wishbone_pkg::bus_rsp_t led_mmc_data;

wishbone_pkg::bus_req_t mmc_keys_data;
wishbone_pkg::bus_rsp_t keys_mmc_data;

wishbone_pkg::bus_req_t mmc_uart_data;
wishbone_pkg::bus_rsp_t uart_mmc_data;

wishbone_pkg::bus_req_t mmc_sdcard_data;
wishbone_pkg::bus_rsp_t sdcard_mmc_data;

wishbone_pkg::bus_req_t mmc_debug_data;
wishbone_pkg::bus_rsp_t debug_mmc_data;

`ifndef RISCV_FORMAL
  logic   [5:0]       rvfi_valid;
  logic   [5:0][63:0] rvfi_order;
  logic   [5:0][31:0] rvfi_insn;
  logic   [5:0]       rvfi_trap;
  logic   [5:0]       rvfi_halt;
  logic   [5:0]       rvfi_intr;
  logic   [5:0][ 1:0] rvfi_mode;
  logic   [5:0][ 4:0] rvfi_rs1_addr;
  logic   [5:0][ 4:0] rvfi_rs2_addr;
  logic   [5:0][31:0] rvfi_rs1_rdata;
  logic   [5:0][31:0] rvfi_rs2_rdata;
  logic   [5:0][ 4:0] rvfi_rd_addr;
  logic   [5:0][31:0] rvfi_rd_wdata;
  logic   [5:0][31:0] rvfi_pc_rdata;
  logic   [5:0][31:0] rvfi_pc_wdata;
  logic   [5:0][31:0] rvfi_mem_addr;
  logic   [5:0][ 3:0] rvfi_mem_rmask;
  logic   [5:0][ 3:0] rvfi_mem_wmask;
  logic   [5:0][31:0] rvfi_mem_rdata;
  logic   [5:0][31:0] rvfi_mem_wdata;

  logic   [5:0][63:0] rvfi_csr_mcycle_rmask;
  logic   [5:0][63:0] rvfi_csr_mcycle_wmask;
  logic   [5:0][63:0] rvfi_csr_mcycle_rdata;
  logic   [5:0][63:0] rvfi_csr_mcycle_wdata;

  logic   [5:0][63:0] rvfi_csr_minstret_rmask;
  logic   [5:0][63:0] rvfi_csr_minstret_wmask;
  logic   [5:0][63:0] rvfi_csr_minstret_rdata;
  logic   [5:0][63:0] rvfi_csr_minstret_wdata;
`endif

`ifndef SIM
logic         DDR3_CLK;  //100MHz
logic         ddr3_avl_waitrequest;            //             .waitrequest
logic [25:0]  ddr3_avl_addr;                   //             .address
logic         ddr3_avl_rdata_valid;            //             .readdatavalid
logic [127:0] ddr3_avl_rdata;                  //             .readdata
logic [127:0] ddr3_avl_wdata;                  //             .writedata
logic         ddr3_avl_read_req;               //             .read
logic         ddr3_avl_write_req;              //             .write
logic [8:0]   ddr3_avl_size;                   //             .burstcount
`endif

logic [31:0] IRQ;

// Clock domains:
//   clk        core, caches, bus, CLINT/PLIC: core_pll from FPGA_CLK1_50
//   periph_clk UART, SD host, HDMI pixel clock, mtime timebase: FPGA_CLK2_50
//   DDR3_CLK   DDR3 Avalon port: Qsys PLL from FPGA_CLK1_50
// Peripheral buses cross through wb_cdc bridges. Reset asserts asynchronously
// from KEY[0] (the board reset pin is burned out) or PLL unlock, and releases
// the peripheral domain first and the core last.
localparam CORE_CLK_FREQ = "59.0 MHz";

logic periph_clk;
logic periph_rst;
logic core_pll_locked;
`ifdef SIM
localparam LOCK_BITS = 2;
`else
localparam LOCK_BITS = 10;
`endif
logic [LOCK_BITS-1:0] lock_count;
logic lock_ok;
logic key_rst;

assign periph_clk = FPGA_CLK2_50;
assign key_rst = ~KEY[0];

core_pll #(.OUT_FREQ(CORE_CLK_FREQ)) core_pll (
  .refclk (FPGA_CLK1_50),
  .rst    (1'b0),
  .outclk (clk),
  .locked (core_pll_locked)
);

// The lock must hold for 2**N reference cycles before reset is released.
logic core_pll_locked_sync;
bit_sync lock_sync (.clk(periph_clk), .d(core_pll_locked), .q(core_pll_locked_sync));
always_ff @(posedge periph_clk or posedge key_rst)
  begin
  if(key_rst)
    begin
    lock_count <= '0;
    lock_ok    <= '0;
    end
  else if(!core_pll_locked_sync)
    begin
    lock_count <= '0;
    lock_ok    <= '0;
    end
  else if(!lock_ok)
    begin
    lock_count <= lock_count + 1'b1;
    lock_ok    <= &lock_count;
    end
  end

rst_sync #(.STAGES(3)) periph_rst_sync (
  .clk  (periph_clk),
  .arst (key_rst | ~lock_ok),
  .rst  (periph_rst)
);

rst_sync #(.STAGES(6)) core_rst_sync (
  .clk  (clk),
  .arst (key_rst | ~lock_ok | periph_rst),
  .rst  (rst)
);

// Peripheral-domain signals that cross into the core.
riscv_pkg::ras_error_t uart_ras_error_p, sdcard_ras_error_p;
riscv_pkg::ras_error_t cpu_ras_error, uart_ras_error, ddr3_ras_error, sdcard_ras_error;
logic uart_irq_p, sdcard_irq_p, sdcard_irq, display_irq, keys_irq;
logic mtime_tick;

bit_sync uart_irq_sync (.clk(clk), .d(uart_irq_p), .q(IRQ[0]));
bit_sync sdcard_irq_sync (.clk(clk), .d(sdcard_irq_p), .q(sdcard_irq));

ras_event_cdc uart_ras_cdc (
  .src_clk(periph_clk), .src_rst(periph_rst), .src_event(uart_ras_error_p),
  .dst_clk(clk),        .dst_rst(rst),        .dst_event(uart_ras_error)
);

ras_event_cdc sdcard_ras_cdc (
  .src_clk(periph_clk), .src_rst(periph_rst), .src_event(sdcard_ras_error_p),
  .dst_clk(clk),        .dst_rst(rst),        .dst_event(sdcard_ras_error)
);

// mtime counts at the 50MHz peripheral clock rate (core clock must be >= 50MHz).
tick_cdc mtime_cdc (
  .src_clk(periph_clk), .src_rst(periph_rst),
  .dst_clk(clk),        .dst_rst(rst),
  .dst_tick(mtime_tick)
);

//IRQ tmp
assign IRQ[31:1] = '0;


// The ADC is not used.
assign {ADC_CONVST, ADC_SCK, ADC_SDI} = '0;

wishbone_pkg::bus_req_t cpu_data_req;
wishbone_pkg::bus_rsp_t cpu_data_rsp;
wishbone_pkg::bus_req_t mmc_sys_data;
wishbone_pkg::bus_rsp_t sys_mmc_data;
logic [63:0] mtime;
logic irq_software, irq_timer, irq_external, irq_supervisor_external;
logic [riscv_pkg::REGISTER_PORTS-1:0] cpu_rvfi_valid;
riscv_pkg::rvfi_t [riscv_pkg::REGISTER_PORTS-1:0] cpu_rvfi;

// This top uses the big-endian SystemVerilog memory and peripheral ports.
always_comb begin
  riscv_mmc_data = cpu_data_req;
  riscv_mmc_data.Sel = {cpu_data_req.Sel[0], cpu_data_req.Sel[1],
                        cpu_data_req.Sel[2], cpu_data_req.Sel[3]};
  riscv_mmc_data.Data = {cpu_data_req.Data[7:0], cpu_data_req.Data[15:8],
                         cpu_data_req.Data[23:16], cpu_data_req.Data[31:24]};
  cpu_data_rsp = mmc_riscv_data;
  cpu_data_rsp.Data = {mmc_riscv_data.Data[7:0], mmc_riscv_data.Data[15:8],
                       mmc_riscv_data.Data[23:16], mmc_riscv_data.Data[31:24]};
end

// The core's L1s cache the DDR3 window and refill from the L2 (cache_hier)
// over these line ports; framebuffer cleans pass through the core's L1D first.
wishbone_pkg::dst_req_t cpu_line_inst_req, cpu_line_data_req;
// The L2 and everything below it use offsets into the DDR3 window.
wishbone_pkg::dst_req_t l2_line_inst_req, l2_line_data_req;
always_comb begin
  l2_line_inst_req = cpu_line_inst_req;
  l2_line_data_req = cpu_line_data_req;
  l2_line_inst_req.Adr = cpu_line_inst_req.Adr - wishbone_pkg::DDR3_BASE;
  l2_line_data_req.Adr = cpu_line_data_req.Adr - wishbone_pkg::DDR3_BASE;
end
wishbone_pkg::dst_rsp_t cpu_line_inst_rsp, cpu_line_data_rsp;
logic cpu_cache_flush_start, cpu_cache_flush_done;
logic cpu_cache_clean_start, cpu_cache_clean_done;
riscv_pkg::l1_events_t cpu_l1_events;
logic framebuffer_clean_start, framebuffer_clean_done;
logic [wishbone_pkg::DDR3_ADDR_W-1:4] framebuffer_clean_first, framebuffer_clean_last;

de10_cpu riscv (
  .clk(clk),
  .rst(rst),
  .irq_software(irq_software),
  .irq_timer(irq_timer),
  .irq_external(irq_external),
  .irq_supervisor_external(irq_supervisor_external),
  .mtime(mtime),
  .ras_error(cpu_ras_error),
  .bus_inst_rsp(mmc_riscv_inst),
  .bus_inst_line_valid(1'b0),
  .bus_inst_line_data('0),
  .bus_inst_req(riscv_mmc_inst),
  .bus_data_rsp(cpu_data_rsp),
  .bus_data_req(cpu_data_req),
  .line_inst_req(cpu_line_inst_req),
  .line_inst_rsp(cpu_line_inst_rsp),
  .line_data_req(cpu_line_data_req),
  .line_data_rsp(cpu_line_data_rsp),
  .cache_flush_start(cpu_cache_flush_start),
  .cache_flush_done(cpu_cache_flush_done),
  .cache_clean_start(cpu_cache_clean_start),
  .cache_clean_first(wishbone_pkg::DDR3_BASE[31:4] + 28'(framebuffer_clean_first)),
  .cache_clean_last(wishbone_pkg::DDR3_BASE[31:4] + 28'(framebuffer_clean_last)),
  .cache_clean_done(cpu_cache_clean_done),
  .l1_events(cpu_l1_events),
  .rvfi_valid(cpu_rvfi_valid),
  .rvfi(cpu_rvfi)
);

// Keep the legacy six-channel monitor interface. The core has no CSR trace fields.
genvar lane;
generate
for (lane = 0; lane < $bits(rvfi_valid); lane = lane + 1) begin : gen_legacy_rvfi
  if (lane < riscv_pkg::REGISTER_PORTS) begin : gen_core_lane
    assign rvfi_valid[lane] = cpu_rvfi_valid[lane];
    assign rvfi_order[lane] = cpu_rvfi[lane].order;
    assign rvfi_insn[lane] = cpu_rvfi[lane].insn;
    assign rvfi_trap[lane] = cpu_rvfi[lane].trap;
    assign rvfi_halt[lane] = cpu_rvfi[lane].halt;
    assign rvfi_intr[lane] = cpu_rvfi[lane].intr;
    assign rvfi_mode[lane] = cpu_rvfi[lane].mode;
    assign rvfi_rs1_addr[lane] = cpu_rvfi[lane].rs1_addr;
    assign rvfi_rs2_addr[lane] = cpu_rvfi[lane].rs2_addr;
    assign rvfi_rs1_rdata[lane] = cpu_rvfi[lane].rs1_rdata;
    assign rvfi_rs2_rdata[lane] = cpu_rvfi[lane].rs2_rdata;
    assign rvfi_rd_addr[lane] = cpu_rvfi[lane].rd_addr;
    assign rvfi_rd_wdata[lane] = cpu_rvfi[lane].rd_wdata;
    assign rvfi_pc_rdata[lane] = cpu_rvfi[lane].pc_rdata;
    assign rvfi_pc_wdata[lane] = cpu_rvfi[lane].pc_wdata;
    assign rvfi_mem_addr[lane] = cpu_rvfi[lane].mem_addr;
    assign rvfi_mem_rmask[lane] = cpu_rvfi[lane].mem_rmask;
    assign rvfi_mem_wmask[lane] = cpu_rvfi[lane].mem_wmask;
    assign rvfi_mem_rdata[lane] = cpu_rvfi[lane].mem_rdata;
    assign rvfi_mem_wdata[lane] = cpu_rvfi[lane].mem_wdata;
  end else begin : gen_unused_lane
    assign rvfi_valid[lane] = '0;
    assign rvfi_order[lane] = '0;
    assign rvfi_insn[lane] = '0;
    assign rvfi_trap[lane] = '0;
    assign rvfi_halt[lane] = '0;
    assign rvfi_intr[lane] = '0;
    assign rvfi_mode[lane] = '0;
    assign rvfi_rs1_addr[lane] = '0;
    assign rvfi_rs2_addr[lane] = '0;
    assign rvfi_rs1_rdata[lane] = '0;
    assign rvfi_rs2_rdata[lane] = '0;
    assign rvfi_rd_addr[lane] = '0;
    assign rvfi_rd_wdata[lane] = '0;
    assign rvfi_pc_rdata[lane] = '0;
    assign rvfi_pc_wdata[lane] = '0;
    assign rvfi_mem_addr[lane] = '0;
    assign rvfi_mem_rmask[lane] = '0;
    assign rvfi_mem_wmask[lane] = '0;
    assign rvfi_mem_rdata[lane] = '0;
    assign rvfi_mem_wdata[lane] = '0;
  end
end
endgenerate
assign rvfi_csr_mcycle_rmask = '0;
assign rvfi_csr_mcycle_wmask = '0;
assign rvfi_csr_mcycle_rdata = '0;
assign rvfi_csr_mcycle_wdata = '0;
assign rvfi_csr_minstret_rmask = '0;
assign rvfi_csr_minstret_wmask = '0;
assign rvfi_csr_minstret_rdata = '0;
assign rvfi_csr_minstret_wdata = '0;

  // CLINT, PLIC, the hart/SoC RERI banks, and the Ethernet PIO SPI port.
  soc_sys sys (
    .clk(clk),
    .rst(rst),
    .periph_clk(periph_clk),
    .periph_rst(periph_rst),
    .bus_req(mmc_sys_data),
    .bus_rsp(sys_mmc_data),
    .hart_ras_error(cpu_ras_error),
    .uart_ras_error(uart_ras_error),
    .ddr3_ras_error(ddr3_ras_error),
    .sdcard_ras_error(sdcard_ras_error),
    .uart_irq(IRQ[0]),
    .sdcard_irq(sdcard_irq),
    .display_irq(display_irq),
    .keys_irq(keys_irq),
`ifdef SIM
    .eth_miso(1'b0), .eth_int_n(1'b1),
    .eth_sck(), .eth_mosi(), .eth_cs_n(), .eth_reset_n(),
`else
    .eth_miso(W5500_MISO), .eth_int_n(W5500_INT_N),
    .eth_sck(W5500_SCK), .eth_mosi(W5500_MOSI),
    .eth_cs_n(W5500_CS_N), .eth_reset_n(W5500_RESET_N),
`endif
    .mtime_tick(mtime_tick),
    .mtime(mtime),
    .irq_software(irq_software),
    .irq_timer(irq_timer),
    .irq_external(irq_external),
    .irq_supervisor_external(irq_supervisor_external)
  );

  // The instruction bus only decodes executable regions; fetches elsewhere
  // get Err (an instruction access fault).
  mmc_wb #(.EXEC_ONLY(1'b1)) mmc_inst (
    .clk         (clk),
    .rst         (rst),
    
    .riscv_mmc_flat_i  (riscv_mmc_inst),
    .mmc_riscv_flat_o  (mmc_riscv_inst),
  
    .mmc_mem_flat_o    (mmc_mem_inst),
    .mem_mmc_flat_i    (mem_mmc_inst),
  
    .mmc_ddr3_flat_o   (mmc_ddr3_inst),
    .ddr3_mmc_flat_i   (ddr3_mmc_inst),
  
    .mmc_ddr3cntl_flat_o   (mmc_ddr3cntl_inst),
    .ddr3cntl_mmc_flat_i   ('0),
  
    .mmc_led_flat_o    (mmc_led_inst),
    .led_mmc_flat_i    ('0),
  
    .mmc_keys_flat_o   (mmc_keys_inst),
    .keys_mmc_flat_i    ('0),
  
    .mmc_uart_flat_o   (mmc_uart_inst),
    .uart_mmc_flat_i    ('0),
  
    .mmc_sdcard_flat_o (mmc_sdcard_inst),
    .sdcard_mmc_flat_i  ('0),
    .mmc_display_o     (),
    .display_mmc_i     ('0),
  
    .mmc_debug_flat_o  (mmc_debug_inst),
    .debug_mmc_flat_i  (debug_mmc_inst),

    .mmc_sys_flat_o    (),
    .sys_mmc_flat_i    ('0)
  );
  
  mmc_wb mmc_data (
    .clk         (clk),
    .rst         (rst),
    
    .riscv_mmc_flat_i  (riscv_mmc_data),
    .mmc_riscv_flat_o  (mmc_riscv_data),
  
    .mmc_mem_flat_o    (mmc_mem_data),
    .mem_mmc_flat_i    (mem_mmc_data),
  
    .mmc_ddr3_flat_o   (mmc_ddr3_data),
    .ddr3_mmc_flat_i   (ddr3_mmc_data),
  
    .mmc_ddr3cntl_flat_o   (mmc_ddr3cntl_data),
    .ddr3cntl_mmc_flat_i   (ddr3cntl_mmc_data),
  
    .mmc_led_flat_o    (mmc_led_data),
    .led_mmc_flat_i    (led_mmc_data),
  
    .mmc_keys_flat_o   (mmc_keys_data),
    .keys_mmc_flat_i   (keys_mmc_data),
  
    .mmc_uart_flat_o   (mmc_uart_data),
    .uart_mmc_flat_i   (uart_mmc_data),
  
    .mmc_sdcard_flat_o (mmc_sdcard_data),
    .sdcard_mmc_flat_i (sdcard_mmc_data),
    .mmc_display_o     (mmc_display_data),
    .display_mmc_i     (display_mmc_data),
  
    .mmc_debug_flat_o  (mmc_debug_data),
    .debug_mmc_flat_i  (debug_mmc_data),

    .mmc_sys_flat_o    (mmc_sys_data),
    .sys_mmc_flat_i    (sys_mmc_data)
  );
  
  mem #(.SIZE(15)) mem (
    .clk         (clk),
    .rst         (rst),
  
    .bus_inst_flat_i                (mmc_mem_inst),
    .bus_inst_flat_o                (mem_mmc_inst),   
  
    .bus_data_flat_i                (mmc_mem_data),
    .bus_data_flat_o                (mem_mmc_data)
  );
  
  // DDR3 memory path: the core's L1 instruction/data caches refill from a
  // unified L2 in M10K, in front of the DDR3 interface. The DDR3CNTL flush
  // register flushes the whole hierarchy. The core never sends the DDR3 window
  // to its uncached ports, so mmc_wb's DDR3 targets only answer with Err.
  always_ff @(posedge clk) begin
    ddr3_mmc_inst <= '0;
    ddr3_mmc_data <= '0;
    ddr3_mmc_inst.Ack <= mmc_ddr3_inst.Cyc && mmc_ddr3_inst.Stb;
    ddr3_mmc_inst.Err <= mmc_ddr3_inst.Cyc && mmc_ddr3_inst.Stb;
    ddr3_mmc_data.Ack <= mmc_ddr3_data.Cyc && mmc_ddr3_data.Stb;
    ddr3_mmc_data.Err <= mmc_ddr3_data.Cyc && mmc_ddr3_data.Stb;
    if (rst) begin
      ddr3_mmc_inst <= '0;
      ddr3_mmc_data <= '0;
    end
  end
  wishbone_pkg::dst_req_t cache_ddr3_req;
  wishbone_pkg::dst_rsp_t ddr3_cache_rsp;
  wishbone_pkg::dst_req_t framebuffer_req, shared_ddr3_req;
  wishbone_pkg::dst_rsp_t framebuffer_rsp, shared_ddr3_rsp;
  logic [7:0]             framebuffer_len, shared_ddr3_len;
  logic                   ddr3_flush_start;
  logic                   ddr3_flush_done;

  ddr3_cntl ddr3_cntl (
    .clk             (clk),
    .rst             (rst),
    .flushStart      (ddr3_flush_start),
    .flushDone       (ddr3_flush_done),
    .bus_data_flat_i (mmc_ddr3cntl_data),
    .bus_data_flat_o (ddr3cntl_mmc_data)
  );

  cache_hier #(
    .L2_SETS   (4096),  // 256KB, 4-way
    .L2_WAYS   (4),
    .ADDR_W    (wishbone_pkg::DDR3_ADDR_W)
  ) cache (
    .clk             (clk),
    .rst             (rst),
    .flush_start     (ddr3_flush_start),
    .flush_done      (ddr3_flush_done),
    .clean_start     (framebuffer_clean_start),
    .clean_done      (framebuffer_clean_done),
    .clean_first     (framebuffer_clean_first),
    .clean_last      (framebuffer_clean_last),
    .l1_flush_start  (cpu_cache_flush_start),
    .l1_flush_done   (cpu_cache_flush_done),
    .l1_clean_start  (cpu_cache_clean_start),
    .l1_clean_done   (cpu_cache_clean_done),
    .line_inst_flat_i(l2_line_inst_req),
    .line_inst_flat_o(cpu_line_inst_rsp),
    .line_data_flat_i(l2_line_data_req),
    .line_data_flat_o(cpu_line_data_rsp),
    .mem_flat_o      (cache_ddr3_req),
    .mem_flat_i      (ddr3_cache_rsp)
  );

  ddr3_line_arb ddr3_arb (
    .clk(clk), .rst(rst),
    .cpu_req(cache_ddr3_req), .cpu_rsp(ddr3_cache_rsp),
    .display_req(framebuffer_req), .display_len(framebuffer_len), .display_rsp(framebuffer_rsp),
    .mem_req(shared_ddr3_req), .mem_len(shared_ddr3_len), .mem_rsp(shared_ddr3_rsp)
  );

  ddr3 ddr3 (
    .clk                  (clk),
    .ddr3_clk             (DDR3_CLK),
    .rst                  (rst),

    .ddr3_avl_waitrequest (ddr3_avl_waitrequest),
    .ddr3_avl_addr        (ddr3_avl_addr),
    .ddr3_avl_rdata_valid (ddr3_avl_rdata_valid),
    .ddr3_avl_rdata       (ddr3_avl_rdata),
    .ddr3_avl_wdata       (ddr3_avl_wdata),
    .ddr3_avl_read_req    (ddr3_avl_read_req),
    .ddr3_avl_write_req   (ddr3_avl_write_req),
    .ddr3_avl_size        (ddr3_avl_size),

    .bus_flat_i           (shared_ddr3_req),
    .bus_len_i            (shared_ddr3_len),
    .bus_flat_o           (shared_ddr3_rsp),

    .ras_error            (ddr3_ras_error)
  );

  led led (
    .clk(clk),
    .rst(rst),
    .LED(LED),
    .bus_req(mmc_led_data),
    .bus_rsp(led_mmc_data)
  );
  
  keys keys (
    .clk(clk),
    .rst(rst),
    .KEY(KEY),
    .bus_req(mmc_keys_data),
    .bus_rsp(keys_mmc_data),
    .irq(keys_irq)
  );
  
`ifdef SOC_RUNNER
  assign sim_frame_start = framebuffer_clean_start;
  assign sim_vblank = display_vblank_start;
  assign sim_display_front = display.front;
  assign sim_display_ctrl = display.act_ctrl;
  assign sim_display_width = display.act_width;
  assign sim_display_height = display.act_height;
  assign sim_display_stride = display.act_stride;
  assign sim_display_border = display.border;
  `include "soc_profile.svh"
`endif

  // HDMI scanout: registers and line fetch in the core domain, pixel timing
  // from periph_clk. The simulator renders the front buffer from its DDR3
  // model at each vertical blank instead of fetching lines.
  logic display_vblank_start, hdmi_scl_oe, hdmi_sda_oe, hdmi_sda_in;
`ifdef SOC_RUNNER
  localparam bit SCANOUT_FETCH = 1'b0;
`else
  localparam bit SCANOUT_FETCH = 1'b1;
`endif
  hdmi_display #(.SCANOUT_FETCH(SCANOUT_FETCH)) display (
    .clk(clk), .rst(rst),
    .bus_req(mmc_display_data), .bus_rsp(display_mmc_data),
    .mem_req(framebuffer_req), .mem_len(framebuffer_len), .mem_rsp(framebuffer_rsp),
    .clean_start(framebuffer_clean_start),
    .clean_first(framebuffer_clean_first),
    .clean_last(framebuffer_clean_last),
    .clean_done(framebuffer_clean_done),
    .vblank_start(display_vblank_start),
    .irq(display_irq),
    .pclk(periph_clk), .prst(periph_rst),
    .tx_clk(HDMI_TX_CLK), .tx_de(HDMI_TX_DE), .tx_hs(HDMI_TX_HS), .tx_vs(HDMI_TX_VS),
    .tx_d(HDMI_TX_D), .tx_int_n(HDMI_TX_INT),
    .scl_oe(hdmi_scl_oe), .sda_oe(hdmi_sda_oe), .sda_in(hdmi_sda_in)
  );
`ifdef SIM
  // No ADV7513 model: every setup write is acknowledged.
  assign hdmi_sda_in = 1'b0;
`else
  assign HDMI_I2C_SCL = hdmi_scl_oe ? 1'b0 : 1'bz;
  assign HDMI_I2C_SDA = hdmi_sda_oe ? 1'b0 : 1'bz;
  assign hdmi_sda_in = HDMI_I2C_SDA;
`endif

  // UART and SD host run in the peripheral domain.
  wishbone_pkg::bus_req_t mmc_uart_data_p, mmc_sdcard_data_p;
  wishbone_pkg::bus_rsp_t uart_mmc_data_p, sdcard_mmc_data_p;

  wb_cdc uart_cdc (
    .s_clk (clk),        .s_rst (rst),
    .s_req (mmc_uart_data),   .s_rsp (uart_mmc_data),
    .m_clk (periph_clk), .m_rst (periph_rst),
    .m_req (mmc_uart_data_p), .m_rsp (uart_mmc_data_p)
  );

  wb_cdc sdcard_cdc (
    .s_clk (clk),        .s_rst (rst),
    .s_req (mmc_sdcard_data),   .s_rsp (sdcard_mmc_data),
    .m_clk (periph_clk), .m_rst (periph_rst),
    .m_req (mmc_sdcard_data_p), .m_rsp (sdcard_mmc_data_p)
  );

  // The 16550 console is the board's USB-UART (HPS UART0 pins, lent through
  // LoanIO once the ARM hands them over with hps_gp_out[1]). CTS holds
  // output until then, so nothing is lost before the handoff; SW[0] up
  // releases it for a JTAG UART-only setup. Every character is also mirrored
  // to the JTAG UART, and input is accepted from either.
  logic console_tx_valid, console_rx_valid, console_rx_ready;
  logic [7:0] console_tx_data, console_rx_data;
  logic uart_txd, uart_rxd, uart_cts, uart_rts_unused, uart_gnd_unused;

  uart uart (
    .clk(periph_clk),
    .rst(periph_rst),
    .IRQ(uart_irq_p),
    .GND(uart_gnd_unused),
    .TXD(uart_txd),
    .RXD(uart_rxd),
    .CTS(uart_cts),
    .RTS(uart_rts_unused),
    .aux_tx_valid(console_tx_valid),
    .aux_tx_data(console_tx_data),
    .aux_rx_valid(console_rx_valid),
    .aux_rx_data(console_rx_data),
    .aux_rx_ready(console_rx_ready),
    .bus_req(mmc_uart_data_p),
    .bus_rsp(uart_mmc_data_p),
    .ras_error(uart_ras_error_p)
  );

`ifdef SIM
  logic uart_txd_unused;
  assign uart_txd_unused = uart_txd;
  assign uart_rxd = 1'b1;
  assign uart_cts = 1'b1;
  assign sim_console_tx_valid = console_tx_valid;
  assign sim_console_tx_data = console_tx_data;
  assign console_rx_valid = sim_console_rx_valid;
  assign console_rx_data = sim_console_rx_data;
  assign sim_console_rx_ready = console_rx_ready;
`else
  jtag_uart jtag_uart (
    .clk(periph_clk),
    .rst(periph_rst),
    .tx_valid(console_tx_valid),
    .tx_data(console_tx_data),
    .rx_valid(console_rx_valid),
    .rx_data(console_rx_data),
    .rx_ready(console_rx_ready)
  );
`endif

  // Native 4-bit SD host on the onboard microSD slot. On the board the slot's
  // pins belong to the HPS until its U-Boot hands them over (hps_gp_out[0]).
  logic sd_grant, sd_clk, sd_clk_oe, sd_cmd_out, sd_cmd_oe, sd_cmd_in;
  logic [3:0] sd_dat_out, sd_dat_oe, sd_dat_in;

  sd_host sdcard (
    .clk(periph_clk), .rst(periph_rst), .grant(sd_grant),
    .bus_req(mmc_sdcard_data_p), .bus_rsp(sdcard_mmc_data_p),
    .ras_error(sdcard_ras_error_p), .irq(sdcard_irq_p),
    .sd_clk(sd_clk), .sd_clk_oe(sd_clk_oe),
    .cmd_out(sd_cmd_out), .cmd_oe(sd_cmd_oe), .cmd_in(sd_cmd_in),
    .dat_out(sd_dat_out), .dat_oe(sd_dat_oe), .dat_in(sd_dat_in)
  );

`ifdef SIM
  logic sd_clk_oe_unused;
  assign sd_grant = 1'b1;
  assign sd_clk_oe_unused = sd_clk_oe;
  assign SD_CLK = sd_clk;
  assign SD_CMD_OUT = sd_cmd_out;
  assign SD_CMD_OE = sd_cmd_oe;
  assign sd_cmd_in = SD_CMD_IN;
  assign SD_DAT_OUT = sd_dat_out;
  assign SD_DAT_OE = sd_dat_oe;
  assign sd_dat_in = SD_DAT_IN;
`endif

  debug #(.SIZE(7)) debug (
    .clk         (clk),
    .rst         (rst),
  
    .bus_inst_flat_i                (mmc_debug_inst),
    .bus_inst_flat_o                (debug_mmc_inst),   
  
    .bus_data_flat_i                (mmc_debug_data),
    .bus_data_flat_o                (debug_mmc_data)
  );
  
  `ifndef SIM
  logic [66:0] hps_loan_in, hps_loan_out, hps_loan_oe;
  logic [31:0] hps_gp_in, hps_gp_out;

  localparam int SD_CMD = 36, SD_D0 = 38, SD_D1 = 39, SD_CLK = 45, SD_D2 = 46, SD_D3 = 47;
  localparam int UART_RX = 49, UART_TX = 50;
  logic console_grant, console_sw;

  bit_sync sd_grant_sync (.clk(periph_clk), .d(hps_gp_out[0]), .q(sd_grant));
  bit_sync console_grant_sync (.clk(periph_clk), .d(hps_gp_out[1]), .q(console_grant));
  bit_sync console_sw_sync (.clk(periph_clk), .d(SW[0]), .q(console_sw));
  assign uart_cts = console_grant || console_sw;
  assign uart_rxd = !console_grant || hps_loan_in[UART_RX];
  assign sd_cmd_in = hps_loan_in[SD_CMD];
  assign sd_dat_in = {hps_loan_in[SD_D3], hps_loan_in[SD_D2], hps_loan_in[SD_D1], hps_loan_in[SD_D0]};
  always_comb begin
    hps_loan_out = '0;
    hps_loan_oe = '0;
    hps_loan_out[UART_TX] = uart_txd;
    hps_loan_oe[UART_TX] = console_grant;
    hps_loan_out[SD_CLK] = sd_clk;
    hps_loan_oe[SD_CLK] = sd_clk_oe;
    hps_loan_out[SD_CMD] = sd_cmd_out;
    hps_loan_oe[SD_CMD] = sd_cmd_oe;
    {hps_loan_out[SD_D3], hps_loan_out[SD_D2], hps_loan_out[SD_D1], hps_loan_out[SD_D0]} = sd_dat_out;
    {hps_loan_oe[SD_D3], hps_loan_oe[SD_D2], hps_loan_oe[SD_D1], hps_loan_oe[SD_D0]} = sd_dat_oe;
  end
  // Read back by the HPS: "SD" signature and the grants as seen by the FPGA.
  assign hps_gp_in = {16'h5344, 14'b0, console_grant, sd_grant};

  soc_system u0 (
    //Clock&Reset
    .clk_clk                               ( FPGA_CLK1_50 ),                               //                            clk.clk
    .ddr3_clk_clk                          ( DDR3_CLK ),                             //                    clk_ddr3.clk
    .hps_io_hps_io_gpio_inst_LOANIO36 (HPS_SD_CMD),
    .hps_io_hps_io_gpio_inst_LOANIO38 (HPS_SD_DAT[0]),
    .hps_io_hps_io_gpio_inst_LOANIO39 (HPS_SD_DAT[1]),
    .hps_io_hps_io_gpio_inst_LOANIO45 (HPS_SD_CLK),
    .hps_io_hps_io_gpio_inst_LOANIO46 (HPS_SD_DAT[2]),
    .hps_io_hps_io_gpio_inst_LOANIO47 (HPS_SD_DAT[3]),
    .hps_io_hps_io_gpio_inst_LOANIO49 (HPS_UART_RX),
    .hps_io_hps_io_gpio_inst_LOANIO50 (HPS_UART_TX),
    .hps_gp_gp_in (hps_gp_in), .hps_gp_gp_out (hps_gp_out),
    .hps_loan_in (hps_loan_in), .hps_loan_out (hps_loan_out), .hps_loan_oe (hps_loan_oe),
    
    //HPS ddr3
    .memory_mem_a                          ( HPS_DDR3_ADDR),                       //                memory.mem_a
    .memory_mem_ba                         ( HPS_DDR3_BA),                         //                .mem_ba
    .memory_mem_ck                         ( HPS_DDR3_CK_P),                       //                .mem_ck
    .memory_mem_ck_n                       ( HPS_DDR3_CK_N),                       //                .mem_ck_n
    .memory_mem_cke                        ( HPS_DDR3_CKE),                        //                .mem_cke
    .memory_mem_cs_n                       ( HPS_DDR3_CS_N),                       //                .mem_cs_n
    .memory_mem_ras_n                      ( HPS_DDR3_RAS_N),                      //                .mem_ras_n
    .memory_mem_cas_n                      ( HPS_DDR3_CAS_N),                      //                .mem_cas_n
    .memory_mem_we_n                       ( HPS_DDR3_WE_N),                       //                .mem_we_n
    .memory_mem_reset_n                    ( HPS_DDR3_RESET_N),                    //                .mem_reset_n
    .memory_mem_dq                         ( HPS_DDR3_DQ),                         //                .mem_dq
    .memory_mem_dqs                        ( HPS_DDR3_DQS_P),                      //                .mem_dqs
    .memory_mem_dqs_n                      ( HPS_DDR3_DQS_N),                      //                .mem_dqs_n
    .memory_mem_odt                        ( HPS_DDR3_ODT),                        //                .mem_odt
    .memory_mem_dm                         ( HPS_DDR3_DM),                         //                .mem_dm
    .memory_oct_rzqin                      ( HPS_DDR3_RZQ),                        //                .oct_rzqin
    
    .ddr3_hps_f2h_sdram0_clock_clk          (DDR3_CLK),          // ddr3_0_hps_f2h_sdram0_clock.clk
    .ddr3_hps_f2h_sdram0_data_address       (ddr3_avl_addr),       //  ddr3_0_hps_f2h_sdram0_data.address
    .ddr3_hps_f2h_sdram0_data_read          (ddr3_avl_read_req),          //                            .read
    .ddr3_hps_f2h_sdram0_data_readdata      (ddr3_avl_rdata),      //                            .readdata
    .ddr3_hps_f2h_sdram0_data_write         (ddr3_avl_write_req),         //                            .write
    .ddr3_hps_f2h_sdram0_data_writedata     (ddr3_avl_wdata),     //                            .writedata
    .ddr3_hps_f2h_sdram0_data_readdatavalid (ddr3_avl_rdata_valid), //                            .readdatavalid
    .ddr3_hps_f2h_sdram0_data_waitrequest   (ddr3_avl_waitrequest),   //                            .waitrequest
    .ddr3_hps_f2h_sdram0_data_byteenable    (16'hffff),    //                            .byteenable
    .ddr3_hps_f2h_sdram0_data_burstcount    (ddr3_avl_size)     //                            .burstcount
  );
  `endif
       
endmodule
