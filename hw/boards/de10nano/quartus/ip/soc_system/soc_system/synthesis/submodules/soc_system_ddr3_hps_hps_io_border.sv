// (C) 2001-2025 Altera Corporation. All rights reserved.
// Your use of Altera Corporation's design tools, logic functions and other 
// software and tools, and its AMPP partner logic functions, and any output 
// files from any of the foregoing (including device programming or simulation 
// files), and any associated documentation or information are expressly subject 
// to the terms and conditions of the Altera Program License Subscription 
// Agreement, Altera IP License Agreement, or other applicable 
// license agreement, including, without limitation, that your use is for the 
// sole purpose of programming logic devices manufactured by Altera and sold by 
// Altera or its authorized distributors.  Please refer to the applicable 
// agreement for further details.


module soc_system_ddr3_hps_hps_io_border(
// gpio_loanio
  output wire [29 - 1 : 0 ] gpio_loanio_loanio0_i
 ,input wire [29 - 1 : 0 ] gpio_loanio_loanio0_oe
 ,input wire [29 - 1 : 0 ] gpio_loanio_loanio0_o
 ,output wire [29 - 1 : 0 ] gpio_loanio_loanio1_i
 ,input wire [29 - 1 : 0 ] gpio_loanio_loanio1_oe
 ,input wire [29 - 1 : 0 ] gpio_loanio_loanio1_o
 ,output wire [9 - 1 : 0 ] gpio_loanio_loanio2_i
 ,input wire [9 - 1 : 0 ] gpio_loanio_loanio2_oe
 ,input wire [9 - 1 : 0 ] gpio_loanio_loanio2_o
// memory
 ,output wire [15 - 1 : 0 ] mem_a
 ,output wire [3 - 1 : 0 ] mem_ba
 ,output wire [1 - 1 : 0 ] mem_ck
 ,output wire [1 - 1 : 0 ] mem_ck_n
 ,output wire [1 - 1 : 0 ] mem_cke
 ,output wire [1 - 1 : 0 ] mem_cs_n
 ,output wire [1 - 1 : 0 ] mem_ras_n
 ,output wire [1 - 1 : 0 ] mem_cas_n
 ,output wire [1 - 1 : 0 ] mem_we_n
 ,output wire [1 - 1 : 0 ] mem_reset_n
 ,inout wire [32 - 1 : 0 ] mem_dq
 ,inout wire [4 - 1 : 0 ] mem_dqs
 ,inout wire [4 - 1 : 0 ] mem_dqs_n
 ,output wire [1 - 1 : 0 ] mem_odt
 ,output wire [4 - 1 : 0 ] mem_dm
 ,input wire [1 - 1 : 0 ] oct_rzqin
// hps_io
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO36
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO38
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO39
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO45
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO46
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO47
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO49
 ,inout wire [1 - 1 : 0 ] hps_io_gpio_inst_LOANIO50
);

assign hps_io_gpio_inst_LOANIO36 = intermediate[1] ? intermediate[0] : 'z;
assign hps_io_gpio_inst_LOANIO38 = intermediate[3] ? intermediate[2] : 'z;
assign hps_io_gpio_inst_LOANIO39 = intermediate[5] ? intermediate[4] : 'z;
assign hps_io_gpio_inst_LOANIO45 = intermediate[7] ? intermediate[6] : 'z;
assign hps_io_gpio_inst_LOANIO46 = intermediate[9] ? intermediate[8] : 'z;
assign hps_io_gpio_inst_LOANIO47 = intermediate[11] ? intermediate[10] : 'z;
assign hps_io_gpio_inst_LOANIO49 = intermediate[13] ? intermediate[12] : 'z;
assign hps_io_gpio_inst_LOANIO50 = intermediate[15] ? intermediate[14] : 'z;

wire [16 - 1 : 0] intermediate;

wire [42 - 1 : 0] floating;

cyclonev_hps_peripheral_gpio gpio_inst(
 .GPIO1_PORTA_I({
    hps_io_gpio_inst_LOANIO50[0:0] // 21:21
   ,hps_io_gpio_inst_LOANIO49[0:0] // 20:20
   ,floating[39:39] // 19:19
   ,hps_io_gpio_inst_LOANIO47[0:0] // 18:18
   ,hps_io_gpio_inst_LOANIO46[0:0] // 17:17
   ,hps_io_gpio_inst_LOANIO45[0:0] // 16:16
   ,floating[4:0] // 15:11
   ,hps_io_gpio_inst_LOANIO39[0:0] // 10:10
   ,hps_io_gpio_inst_LOANIO38[0:0] // 9:9
   ,floating[5:5] // 8:8
   ,hps_io_gpio_inst_LOANIO36[0:0] // 7:7
   ,floating[12:6] // 6:0
  })
,.LOANIO1_O({
    gpio_loanio_loanio1_o[28:0] // 28:0
  })
,.LOANIO0_OE({
    gpio_loanio_loanio0_oe[28:0] // 28:0
  })
,.LOANIO0_I({
    gpio_loanio_loanio0_i[28:0] // 28:0
  })
,.GPIO1_PORTA_OE({
    intermediate[15:15] // 21:21
   ,intermediate[13:13] // 20:20
   ,floating[40:40] // 19:19
   ,intermediate[11:11] // 18:18
   ,intermediate[9:9] // 17:17
   ,intermediate[7:7] // 16:16
   ,floating[17:13] // 15:11
   ,intermediate[5:5] // 10:10
   ,intermediate[3:3] // 9:9
   ,floating[18:18] // 8:8
   ,intermediate[1:1] // 7:7
   ,floating[25:19] // 6:0
  })
,.LOANIO2_O({
    gpio_loanio_loanio2_o[8:0] // 8:0
  })
,.LOANIO1_I({
    gpio_loanio_loanio1_i[28:0] // 28:0
  })
,.LOANIO2_I({
    gpio_loanio_loanio2_i[8:0] // 8:0
  })
,.LOANIO2_OE({
    gpio_loanio_loanio2_oe[8:0] // 8:0
  })
,.GPIO1_PORTA_O({
    intermediate[14:14] // 21:21
   ,intermediate[12:12] // 20:20
   ,floating[41:41] // 19:19
   ,intermediate[10:10] // 18:18
   ,intermediate[8:8] // 17:17
   ,intermediate[6:6] // 16:16
   ,floating[30:26] // 15:11
   ,intermediate[4:4] // 10:10
   ,intermediate[2:2] // 9:9
   ,floating[31:31] // 8:8
   ,intermediate[0:0] // 7:7
   ,floating[38:32] // 6:0
  })
,.LOANIO1_OE({
    gpio_loanio_loanio1_oe[28:0] // 28:0
  })
,.LOANIO0_O({
    gpio_loanio_loanio0_o[28:0] // 28:0
  })
);


hps_sdram hps_sdram_inst(
 .mem_dq({
    mem_dq[31:0] // 31:0
  })
,.mem_odt({
    mem_odt[0:0] // 0:0
  })
,.mem_ras_n({
    mem_ras_n[0:0] // 0:0
  })
,.mem_dqs_n({
    mem_dqs_n[3:0] // 3:0
  })
,.mem_dqs({
    mem_dqs[3:0] // 3:0
  })
,.mem_dm({
    mem_dm[3:0] // 3:0
  })
,.mem_we_n({
    mem_we_n[0:0] // 0:0
  })
,.mem_cas_n({
    mem_cas_n[0:0] // 0:0
  })
,.mem_ba({
    mem_ba[2:0] // 2:0
  })
,.mem_a({
    mem_a[14:0] // 14:0
  })
,.mem_cs_n({
    mem_cs_n[0:0] // 0:0
  })
,.mem_ck({
    mem_ck[0:0] // 0:0
  })
,.mem_cke({
    mem_cke[0:0] // 0:0
  })
,.oct_rzqin({
    oct_rzqin[0:0] // 0:0
  })
,.mem_reset_n({
    mem_reset_n[0:0] // 0:0
  })
,.mem_ck_n({
    mem_ck_n[0:0] // 0:0
  })
);

endmodule

