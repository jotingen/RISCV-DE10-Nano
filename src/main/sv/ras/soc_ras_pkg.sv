// SoC RERI error bank (soc_sys page 1) unit/site codes. Events use the sv-riscv
// riscv_pkg::ras_error_t record, so info_0 = {detail, site, unit, pc = 0}.
package soc_ras_pkg;
  localparam logic [7:0] EC_OTHER = 8'd1;  // RERI "other unspecified error"

  localparam logic [7:0] UNIT_UART = 8'd1;
  localparam logic [7:0] UNIT_DDR3 = 8'd2;
  localparam logic [7:0] UNIT_SDCARD = 8'd3;

  // UART sites; detail[7:0] holds the received byte.
  localparam logic [7:0] SITE_UART_OVERRUN = 8'd1;  // RX FIFO full, byte dropped
  localparam logic [7:0] SITE_UART_PARITY = 8'd2;
  localparam logic [7:0] SITE_UART_FRAMING = 8'd3;  // Stop bit sampled low

  // DDR3 (HPS f2h_sdram Avalon-MM) sites.
  localparam logic [7:0] SITE_DDR3_RDATA = 8'd1;  // readdatavalid with no read pending
  localparam logic [7:0] SITE_DDR3_OVERFLOW = 8'd2;  // Response FIFO full, beat dropped
  localparam logic [7:0] SITE_DDR3_STATE = 8'd3;  // Illegal FSM state, recovered to idle

  // SD-card sites; detail[5:0] holds the command index.
  localparam logic [7:0] SITE_SD_RSP_TIMEOUT = 8'd1;  // No R1 start bit (card absent)
  localparam logic [7:0] SITE_SD_DATA_TIMEOUT = 8'd2;  // No data start token

  // Asynchronous device errors consumed by no instruction, so pc/insn/seq are zero.
  function automatic riscv_pkg::ras_error_t soc_event(
    input logic [1:0] sev,
    input logic [7:0] ec,
    input logic [7:0] unit,
    input logic [7:0] site,
    input logic [15:0] detail
  );
    soc_event = '0;
    soc_event.valid = 1'b1;
    soc_event.sev = sev;
    soc_event.pri = 2'd1;
    soc_event.ec = ec;
    soc_event.unit = unit;
    soc_event.site = site;
    soc_event.detail = detail;
  endfunction
endpackage
