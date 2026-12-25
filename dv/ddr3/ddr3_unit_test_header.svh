`include "svunit_defines.svh"

`include "dv/common/clk_and_reset.svh"
`include "dv/common/ddr3_clk_and_reset.svh"

`include "hw/rtl/soc/wishbone_pkg.sv"
`include "third_party/sv-riscv/rtl/riscv_csr_pkg.svh"
`include "third_party/sv-riscv/rtl/riscv_pkg.svh"
`include "hw/rtl/soc/ras/soc_ras_pkg.sv"

`include "third_party/mor1kx/rtl/verilog/mor1kx_cache_lru.v"

`include "hw/boards/de10nano/rtl/ddr3/ddr3.sv"
`include "hw/boards/de10nano/rtl/ddr3/ddr3_cntl.sv"
`include "hw/rtl/mem/ddr3_cache/ddr3_cache.sv"
`include "hw/rtl/mem/ddr3_cache/ddr3_cache_set.sv"

`include "hw/rtl/prim/altera/ddr3_fifo/ddr3_fifo.v"
`include "hw/rtl/prim/altera/wishbone_buff/wishbone_buff.v"

`include "ddr3_mem.sv"
`include "ddr3_wishbone_driver.sv"
`include "ddr3_wishbone_monitor.sv"

