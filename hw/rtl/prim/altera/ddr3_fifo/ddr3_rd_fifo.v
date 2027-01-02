// Read-data FIFO for the DDR3 interface: Avalon read beats (DDR3 clock,
// 100 MHz, no back-pressure) into the core clock. 256 entries hold a whole
// 256-beat burst, so a burst never overflows however slowly it is drained.
// synopsys translate_off
`timescale 1 ps / 1 ps
// synopsys translate_on
module ddr3_rd_fifo (
	input          aclr,
	input  [127:0] data,
	input          rdclk,
	input          rdreq,
	input          wrclk,
	input          wrreq,
	output [127:0] q,
	output         rdempty,
	output         wrfull);

	dcfifo	dcfifo_component (
				.aclr (aclr),
				.data (data),
				.rdclk (rdclk),
				.rdreq (rdreq),
				.wrclk (wrclk),
				.wrreq (wrreq),
				.q (q),
				.rdempty (rdempty),
				.eccstatus (),
				.rdfull (),
				.rdusedw (),
				.wrempty (),
				.wrfull (wrfull),
				.wrusedw ());
	defparam
		dcfifo_component.intended_device_family = "Cyclone V",
		dcfifo_component.lpm_numwords = 256,
		dcfifo_component.lpm_showahead = "ON",
		dcfifo_component.lpm_type = "dcfifo",
		dcfifo_component.lpm_width = 128,
		dcfifo_component.lpm_widthu = 8,
		dcfifo_component.overflow_checking = "ON",
		dcfifo_component.rdsync_delaypipe = 5,
		dcfifo_component.read_aclr_synch = "ON",
		dcfifo_component.underflow_checking = "OFF",
		dcfifo_component.use_eab = "ON",
		dcfifo_component.write_aclr_synch = "ON",
		dcfifo_component.wrsync_delaypipe = 5;

endmodule
