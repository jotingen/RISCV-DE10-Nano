`include "svunit_defines.svh"

`include "../../../src/test/sv/clk_and_reset.svh"
`include "../../../src/test/sv/ddr3_clk_and_reset.svh"

`include "../../../src/main/sv/wishbone/wishbone_pkg.sv"
`include "../../../submodules/sv-riscv/include/riscv_csr_pkg.svh"
`include "../../../submodules/sv-riscv/include/riscv_pkg.svh"
`include "../../../src/main/sv/ras/soc_ras_pkg.sv"

`include "../../../submodules/mor1kx/rtl/verilog/mor1kx_cache_lru.v"

`include "../../../src/main/sv/de10nano/ddr3/ddr3.sv"
`include "../../../src/main/sv/de10nano/ddr3/ddr3_cntl.sv"
`include "../../../src/main/sv/de10nano/ddr3/ddr3_cache.sv"
`include "../../../src/main/sv/de10nano/ddr3/ddr3_cache_set.sv"
`include "../../../src/main/sv/common/lru_32.sv"
`include "../../../src/main/sv/common/lru_16.sv"

`include "../../../src/main/sv/de10nano/ddr3/ddr3_fifo.v"
`include "../../../src/main/sv/quartus/wishbone_buff/wishbone_buff.v"

`include "ddr3_mem.sv"
`include "ddr3_wishbone_driver.sv"
`include "ddr3_wishbone_monitor.sv"

