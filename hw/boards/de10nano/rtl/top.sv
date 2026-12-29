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

//////////// KEY //////////
input  logic  [1:0]    KEY,

//////////// SW //////////
input  logic  [3:0]    SW,

//////////// ADC //////////
output logic           ADC_CONVST,
output logic           ADC_SCK,
output logic           ADC_SDI,
input  logic           ADC_SDO,

//////////// GPIO_0, GPIO connect to GPIO Default //////////
`ifdef SIM
output logic           GPIO_0_00,
output logic           GPIO_0_01, //UART GND
output logic           GPIO_0_02,
input  logic           GPIO_0_03, //UART RXD
output logic           GPIO_0_04,
output logic           GPIO_0_05, //UART TXD
output logic           GPIO_0_06,
input  logic           GPIO_0_07, //UART CTS
output logic           GPIO_0_08,
output logic           GPIO_0_09, //UART RTS
output logic           GPIO_0_10,
output logic           GPIO_0_11,
output logic           GPIO_0_12,
output logic           GPIO_0_13,
output logic           GPIO_0_14,
output logic           GPIO_0_15,
output logic           GPIO_0_16,
output logic           GPIO_0_17,
output logic           GPIO_0_18,
output logic           GPIO_0_19,
output logic           GPIO_0_20,
output logic           GPIO_0_21,
output logic           GPIO_0_22,
output logic           GPIO_0_23,
output logic           GPIO_0_24,
output logic           GPIO_0_25,
output logic           GPIO_0_26,
output logic           GPIO_0_27,
output logic           GPIO_0_28,
output logic           GPIO_0_29,
output logic           GPIO_0_30,
output logic           GPIO_0_31,
output logic           GPIO_0_32,
output logic           GPIO_0_33,
output logic           GPIO_0_34,
output logic           GPIO_0_35,
`else
inout  wire            GPIO_0_00,
inout  wire            GPIO_0_01,
inout  wire            GPIO_0_02,
inout  wire            GPIO_0_03,
inout  wire            GPIO_0_04,
inout  wire            GPIO_0_05,
inout  wire            GPIO_0_06,
inout  wire            GPIO_0_07,
inout  wire            GPIO_0_08,
inout  wire            GPIO_0_09,
inout  wire            GPIO_0_10,
inout  wire            GPIO_0_11,
inout  wire            GPIO_0_12,
inout  wire            GPIO_0_13,
inout  wire            GPIO_0_14,
inout  wire            GPIO_0_15,
inout  wire            GPIO_0_16,
inout  wire            GPIO_0_17,
inout  wire            GPIO_0_18,
inout  wire            GPIO_0_19,
inout  wire            GPIO_0_20,
inout  wire            GPIO_0_21,
inout  wire            GPIO_0_22,
inout  wire            GPIO_0_23,
inout  wire            GPIO_0_24,
inout  wire            GPIO_0_25,
inout  wire            GPIO_0_26,
inout  wire            GPIO_0_27,
inout  wire            GPIO_0_28,
inout  wire            GPIO_0_29,
inout  wire            GPIO_0_30,
inout  wire            GPIO_0_31,
inout  wire            GPIO_0_32,
inout  wire            GPIO_0_33,
inout  wire            GPIO_0_34,
inout  wire            GPIO_0_35,
`endif

//////////// GPIO_1, GPIO connect to GPIO Default //////////
`ifdef SIM
output logic           GPIO_1_00,
output logic           GPIO_1_01,
output logic           GPIO_1_02,
output logic           GPIO_1_03,
output logic           GPIO_1_04,
output logic           GPIO_1_05,
output logic           GPIO_1_06,
output logic           GPIO_1_07,
output logic           GPIO_1_08,
output logic           GPIO_1_09,
output logic           GPIO_1_10,
output logic           GPIO_1_11,
output logic           GPIO_1_12,
output logic           GPIO_1_13,
output logic           GPIO_1_14,
output logic           GPIO_1_15,
output logic           GPIO_1_16,
output logic           GPIO_1_17,
output logic           GPIO_1_18,
output logic           GPIO_1_19,
output logic           GPIO_1_20,
output logic           GPIO_1_21,
output logic           GPIO_1_22,
output logic           GPIO_1_23,
output logic           GPIO_1_24,
output logic           GPIO_1_25,
output logic           GPIO_1_26,
output logic           GPIO_1_27,
output logic           GPIO_1_28,
output logic           GPIO_1_29,
output logic           GPIO_1_30,
output logic           GPIO_1_31,
output logic           GPIO_1_32,
output logic           GPIO_1_33,
output logic           GPIO_1_34,
output logic           GPIO_1_35,
`else
inout  wire            GPIO_1_00,
inout  wire            GPIO_1_01,
inout  wire            GPIO_1_02,
inout  wire            GPIO_1_03,
inout  wire            GPIO_1_04,
inout  wire            GPIO_1_05,
inout  wire            GPIO_1_06,
inout  wire            GPIO_1_07,
inout  wire            GPIO_1_08,
inout  wire            GPIO_1_09,
inout  wire            GPIO_1_10,
inout  wire            GPIO_1_11,
inout  wire            GPIO_1_12,
inout  wire            GPIO_1_13,
inout  wire            GPIO_1_14,
inout  wire            GPIO_1_15,
inout  wire            GPIO_1_16,
inout  wire            GPIO_1_17,
inout  wire            GPIO_1_18,
inout  wire            GPIO_1_19,
inout  wire            GPIO_1_20,
inout  wire            GPIO_1_21,
inout  wire            GPIO_1_22,
inout  wire            GPIO_1_23,
inout  wire            GPIO_1_24,
inout  wire            GPIO_1_25,
inout  wire            GPIO_1_26,
inout  wire            GPIO_1_27,
inout  wire            GPIO_1_28,
inout  wire            GPIO_1_29,
inout  wire            GPIO_1_30,
inout  wire            GPIO_1_31,
inout  wire            GPIO_1_32,
inout  wire            GPIO_1_33,
inout  wire            GPIO_1_34,
inout  wire            GPIO_1_35,
`endif

//////////// ARDUINO //////////
`ifdef SIM
output logic           ARDUINO_IO_00,
output logic           ARDUINO_IO_01,
output logic           ARDUINO_IO_02,
output logic           ARDUINO_IO_03,
output logic           ARDUINO_IO_04,
output logic           ARDUINO_IO_05,
output logic           ARDUINO_IO_06,
output logic           ARDUINO_IO_07,
output logic           ARDUINO_IO_08,
output logic           ARDUINO_IO_09,
output logic           ARDUINO_IO_10,
output logic           ARDUINO_IO_11,
input  logic           ARDUINO_IO_12,
output logic           ARDUINO_IO_13,
output logic           ARDUINO_IO_14,
output logic           ARDUINO_IO_15,
`else
inout  wire            ARDUINO_IO_00,
inout  wire            ARDUINO_IO_01,
inout  wire            ARDUINO_IO_02,
inout  wire            ARDUINO_IO_03,
inout  wire            ARDUINO_IO_04,
inout  wire            ARDUINO_IO_05,
inout  wire            ARDUINO_IO_06,
inout  wire            ARDUINO_IO_07,
inout  wire            ARDUINO_IO_08,
inout  wire            ARDUINO_IO_09,
inout  wire            ARDUINO_IO_10,
inout  wire            ARDUINO_IO_11,
inout  wire            ARDUINO_IO_12,
inout  wire            ARDUINO_IO_13,
inout  wire            ARDUINO_IO_14,
inout  wire            ARDUINO_IO_15,
`endif

inout  wire            ARDUINO_RESET_N,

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
  output logic [8:0]   ddr3_avl_size
`endif
`ifdef SOC_RUNNER
  , output logic [31:0] sim_uart_divisor
  , output logic [7:0]  sim_uart_lcr
  , output logic        sim_frame_start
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

wishbone_pkg::bus_req_t mmc_touchpad_inst;
wishbone_pkg::bus_rsp_t touchpad_mmc_inst;

wishbone_pkg::bus_req_t mmc_display_data;
wishbone_pkg::bus_rsp_t display_mmc_data;

wishbone_pkg::bus_req_t mmc_displaybuff_inst;
wishbone_pkg::bus_rsp_t displaybuff_mmc_inst;

wishbone_pkg::bus_req_t mmc_consolebuff_inst;
wishbone_pkg::bus_rsp_t consolebuff_mmc_inst;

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
//   periph_clk UART, shield SPI (display/SD), mtime timebase: FPGA_CLK2_50
//   DDR3_CLK   DDR3 Avalon port: Qsys PLL from FPGA_CLK1_50
// Peripheral buses cross through wb_cdc bridges. Reset asserts asynchronously
// from KEY[0] (the board reset pin is burned out) or PLL unlock, and releases
// the peripheral domain first and the core last.
localparam CORE_CLK_FREQ = "75.0 MHz";

logic periph_clk;
logic periph_rst;
logic core_pll_locked;
`ifdef SIM
localparam LOCK_BITS = 2;
`else
localparam LOCK_BITS = 10;
`endif
logic [LOCK_BITS-1:0] lock_count;
logic arst; // ARDUINO_RESET_N from the shield, unused
logic lock_ok;
logic key_rst;

assign periph_clk = FPGA_CLK2_50;

core_pll #(.OUT_FREQ(CORE_CLK_FREQ)) core_pll (
  .refclk (FPGA_CLK1_50),
  .rst    (1'b0),
  .outclk (clk),
  .locked (core_pll_locked)
);

assign key_rst = ~KEY[0];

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
logic uart_irq_p;
logic mtime_tick;

bit_sync uart_irq_sync (.clk(clk), .d(uart_irq_p), .q(IRQ[0]));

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


//HDMI TMP
assign HDMI_TX_CLK = '0;
assign HDMI_TX_DE  = '0;
assign HDMI_TX_D   = '0;
assign HDMI_TX_HS  = '0;
assign HDMI_TX_VS  = '0;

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
wishbone_pkg::dst_rsp_t cpu_line_inst_rsp, cpu_line_data_rsp;
logic cpu_cache_flush_start, cpu_cache_flush_done;
logic cpu_cache_clean_start, cpu_cache_clean_done;
riscv_pkg::l1_events_t cpu_l1_events;
logic framebuffer_clean_start, framebuffer_clean_done;
logic [25:4] framebuffer_clean_first, framebuffer_clean_last;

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
  .cache_clean_first({6'b000100, framebuffer_clean_first}),
  .cache_clean_last({6'b000100, framebuffer_clean_last}),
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

  // CLINT, PLIC, and the hart/SoC RERI error banks.
  soc_sys sys (
    .clk(clk),
    .rst(rst),
    .bus_req(mmc_sys_data),
    .bus_rsp(sys_mmc_data),
    .hart_ras_error(cpu_ras_error),
    .uart_ras_error(uart_ras_error),
    .ddr3_ras_error(ddr3_ras_error),
    .sdcard_ras_error(sdcard_ras_error),
    .uart_irq(IRQ[0]),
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
    .L2_WAYS   (4)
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
    .line_inst_flat_i(cpu_line_inst_req),
    .line_inst_flat_o(cpu_line_inst_rsp),
    .line_data_flat_i(cpu_line_data_req),
    .line_data_flat_o(cpu_line_data_rsp),
    .mem_flat_o      (cache_ddr3_req),
    .mem_flat_i      (ddr3_cache_rsp)
  );

  ddr3_line_arb ddr3_arb (
    .clk(clk), .rst(rst),
    .cpu_req(cache_ddr3_req), .cpu_rsp(ddr3_cache_rsp),
    .display_req(framebuffer_req), .display_rsp(framebuffer_rsp),
    .mem_req(shared_ddr3_req), .mem_rsp(shared_ddr3_rsp)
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
    .bus_rsp(keys_mmc_data)
  );
  
`ifdef SOC_RUNNER
  assign sim_uart_divisor = {16'b0, uart.divisor};
  assign sim_uart_lcr = uart.lcr;
  assign sim_frame_start = framebuffer_clean_start;
  `include "soc_profile.svh"
`endif

  // UART and the shield (display/SD SPI) run in the peripheral domain.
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

  uart uart (
    .clk(periph_clk),
    .rst(periph_rst),
    .IRQ(uart_irq_p),
    .GND(GPIO_0_01),
    .TXD(GPIO_0_05),
    .RXD(GPIO_0_03),
    .CTS(GPIO_0_07),
    .RTS(GPIO_0_09),
    .bus_req(mmc_uart_data_p),
    .bus_rsp(uart_mmc_data_p),
    .ras_error(uart_ras_error_p)
  );
  
  waveshare_tft_touch_shield shield (
    .core_clk(clk),
    .core_rst(rst),
    .framebuffer_req(framebuffer_req),
    .framebuffer_rsp(framebuffer_rsp),
    .framebuffer_clean_start(framebuffer_clean_start),
    .framebuffer_clean_done(framebuffer_clean_done),
    .framebuffer_clean_first(framebuffer_clean_first),
    .framebuffer_clean_last(framebuffer_clean_last),
    .clk (periph_clk),
    .rst (periph_rst),
  
    .arst (arst),
  
    .ADC_CONVST      (ADC_CONVST),     
    .ADC_SCK         (ADC_SCK),        
    .ADC_SDI         (ADC_SDI),        
    .ADC_SDO         (ADC_SDO),        
                                      
    .ARDUINO_IO_00   (ARDUINO_IO_00),
    .ARDUINO_IO_01   (ARDUINO_IO_01),
    .ARDUINO_IO_02   (ARDUINO_IO_02),
    .ARDUINO_IO_03   (ARDUINO_IO_03),
    .ARDUINO_IO_04   (ARDUINO_IO_04),
    .ARDUINO_IO_05   (ARDUINO_IO_05),
    .ARDUINO_IO_06   (ARDUINO_IO_06),
    .ARDUINO_IO_07   (ARDUINO_IO_07),
    .ARDUINO_IO_08   (ARDUINO_IO_08),
    .ARDUINO_IO_09   (ARDUINO_IO_09),
    .ARDUINO_IO_10   (ARDUINO_IO_10),
    .ARDUINO_IO_11   (ARDUINO_IO_11),
    .ARDUINO_IO_12   (ARDUINO_IO_12),
    .ARDUINO_IO_13   (ARDUINO_IO_13),
    .ARDUINO_IO_14   (ARDUINO_IO_14),
    .ARDUINO_IO_15   (ARDUINO_IO_15),
    .ARDUINO_RESET_N (ARDUINO_RESET_N),
  
    .touchpad_data_flat_i              ('0),
    .touchpad_data_flat_o              (),
    .display_data_flat_i               (mmc_display_data),
    .display_data_flat_o               (display_mmc_data),
    .displaybuff_data_flat_i           ('0),
    .displaybuff_data_flat_o           (),
    .consolebuff_data_flat_i           ('0),
    .consolebuff_data_flat_o           (),
                                                                   
    .sdcard_data_flat_i                 (mmc_sdcard_data_p),  
    .sdcard_data_flat_o                 (sdcard_mmc_data_p),
    .sdcard_ras_error                   (sdcard_ras_error_p)
  );
  
  debug #(.SIZE(7)) debug (
    .clk         (clk),
    .rst         (rst),
  
    .bus_inst_flat_i                (mmc_debug_inst),
    .bus_inst_flat_o                (debug_mmc_inst),   
  
    .bus_data_flat_i                (mmc_debug_data),
    .bus_data_flat_o                (debug_mmc_data)
  );
  
  `ifndef SIM
  soc_system u0 (
    //Clock&Reset
    .clk_clk                               ( FPGA_CLK1_50 ),                               //                            clk.clk
    .ddr3_clk_clk                          ( DDR3_CLK ),                             //                    clk_ddr3.clk
    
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
