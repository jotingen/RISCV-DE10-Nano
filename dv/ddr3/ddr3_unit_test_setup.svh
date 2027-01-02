import svunit_pkg::svunit_testcase;

string name = "ddr3_ut";
svunit_testcase svunit_ut;


// Cache sizes default to the board configuration; tests define these before
// including this file to shrink the caches and force frequent evictions.
`ifndef TB_L1I_LINES
`define TB_L1I_LINES 512
`endif
`ifndef TB_L1D_LINES
`define TB_L1D_LINES 512
`endif
`ifndef TB_L2_SETS
`define TB_L2_SETS 4096
`endif
`ifndef TB_L2_WAYS
`define TB_L2_WAYS 4
`endif

`CLK_RESET_FIXTURE(20,10)
`DDR3_CLK_RESET_FIXTURE(3,10)

localparam      MEM_CYC_DELAY = 25*20/3;
localparam      VERBOSE = 0;

logic           ddr3_avl_waitrequest;       
logic [25:0]    ddr3_avl_addr;        
logic           ddr3_avl_rdata_valid; 
logic [127:0]   ddr3_avl_rdata;       
logic [127:0]   ddr3_avl_wdata;       
logic           ddr3_avl_read_req;    
logic           ddr3_avl_write_req;   
logic [8:0]     ddr3_avl_size;

wishbone_pkg::bus_req_t bus_inst_i;
wishbone_pkg::bus_rsp_t bus_inst_o;
wishbone_pkg::bus_req_t bus_data_i;
wishbone_pkg::bus_rsp_t bus_data_o;
riscv_pkg::ras_error_t ras_error;

logic           i_membus_req;
logic           i_membus_write;
logic [31:0]    i_membus_addr;
logic [31:0]    i_membus_data;
logic  [3:0]    i_membus_data_rd_mask;
logic  [3:0]    i_membus_data_wr_mask;

logic           o_membus_ack;
logic [31:0]    o_membus_data;


ddr3_mem mem_dut;
ddr3_mem mem_tst;

ddr3_wishbone_driver bus_inst_driver;
ddr3_wishbone_monitor bus_inst_monitor;

ddr3_wishbone_driver bus_data_driver;
ddr3_wishbone_monitor bus_data_monitor;

initial
begin
  mem_dut  = new();
  mem_dut.randomize_mem();
  mem_dut.name  = "mem_dut";
  mem_dut.verbose = VERBOSE;
  mem_tst = new();
  mem_tst.name = "mem_tst";
  mem_tst.verbose = VERBOSE;

  bus_inst_driver = new();
  bus_inst_driver.name = "bus_ins_drv";
  bus_inst_driver.verbose = VERBOSE;

  bus_inst_monitor = new(mem_tst);
  bus_inst_monitor.name = "bus_ins_mon";
  bus_inst_monitor.verbose = VERBOSE;

  bus_data_driver = new();
  bus_data_driver.name = "bus_data_drv";
  bus_data_driver.verbose = VERBOSE;

  bus_data_monitor = new(mem_tst);
  bus_data_monitor.name = "bus_data_mon";
  bus_data_monitor.verbose = VERBOSE;
end

//DDR3 Emulation
logic [MEM_CYC_DELAY-1:0][25:0]  ddr3_avl_addr_dly;        
logic [MEM_CYC_DELAY-1:0][127:0] ddr3_avl_wdata_dly;       
logic [MEM_CYC_DELAY-1:0]        ddr3_avl_read_req_dly;    
logic [MEM_CYC_DELAY-1:0]        ddr3_avl_write_req_dly;   
logic [MEM_CYC_DELAY-1:0][8:0]   ddr3_avl_size_dly;
logic [25:0]                     ddr3_avl_addr_stgd;        
logic [127:0]                    ddr3_avl_wdata_stgd;       
logic                            ddr3_avl_read_req_stgd;    
logic                            ddr3_avl_write_req_stgd;   
logic [8:0]                      ddr3_avl_size_stgd;

// HPS f2h_sdram0 port behaviour: commands are accepted only while waitrequest
// is low, at most one read is outstanding, and addresses are 128-bit words
// offset by the ddr3 BASE_WORD parameter.
localparam logic [25:0] DDR3_BASE_WORD = 26'h200_0000;
logic ddr3_avl_accept;
logic ddr3_avl_rd_pending;
assign ddr3_avl_accept = (ddr3_avl_read_req | ddr3_avl_write_req) & ~ddr3_avl_waitrequest;

always_ff @(posedge ddr3_clk)
begin
  if(ddr3_avl_accept & ddr3_avl_read_req)
    ddr3_avl_rd_pending <= '1;
  else if(ddr3_avl_rdata_valid)
    ddr3_avl_rd_pending <= '0;
  ddr3_avl_waitrequest <= (ddr3_avl_accept & ddr3_avl_read_req) |
                          (ddr3_avl_rd_pending & ~ddr3_avl_rdata_valid) |
                          ($urandom_range(3,0) == 0);
  if(ddr3_rst)
  begin
    ddr3_avl_rd_pending  <= '0;
    ddr3_avl_waitrequest <= '1;
  end
end

always_ff @(posedge ddr3_clk)
begin
  ddr3_avl_addr_dly[0]      <= ddr3_avl_addr - DDR3_BASE_WORD;
  ddr3_avl_wdata_dly[0]     <= ddr3_avl_wdata;       
  ddr3_avl_read_req_dly[0]  <= ddr3_avl_read_req  & ddr3_avl_accept;
  ddr3_avl_write_req_dly[0] <= ddr3_avl_write_req & ddr3_avl_accept;
  ddr3_avl_size_dly[0]      <= ddr3_avl_size;
  for(int i = 1; i < MEM_CYC_DELAY; i++)
  begin
    ddr3_avl_addr_dly[i]      <= ddr3_avl_addr_dly[i-1];        
    ddr3_avl_wdata_dly[i]     <= ddr3_avl_wdata_dly[i-1];       
    ddr3_avl_read_req_dly[i]  <= ddr3_avl_read_req_dly[i-1];    
    ddr3_avl_write_req_dly[i] <= ddr3_avl_write_req_dly[i-1];   
    ddr3_avl_size_dly[i]      <= ddr3_avl_size_dly[i-1];
  end
  ddr3_avl_addr_stgd      <= ddr3_avl_addr_dly[MEM_CYC_DELAY-1];        
  ddr3_avl_wdata_stgd     <= ddr3_avl_wdata_dly[MEM_CYC_DELAY-1];       
  ddr3_avl_read_req_stgd  <= ddr3_avl_read_req_dly[MEM_CYC_DELAY-1];    
  ddr3_avl_write_req_stgd <= ddr3_avl_write_req_dly[MEM_CYC_DELAY-1];   
  ddr3_avl_size_stgd      <= ddr3_avl_size_dly[MEM_CYC_DELAY-1];
  if(ddr3_rst)
  begin
    ddr3_avl_addr_dly       <= '0;
    ddr3_avl_wdata_dly      <= '0;
    ddr3_avl_read_req_dly   <= '0;
    ddr3_avl_write_req_dly  <= '0;
    ddr3_avl_size_dly       <= '0;
    ddr3_avl_addr_stgd      <= '0;
    ddr3_avl_wdata_stgd     <= '0;
    ddr3_avl_read_req_stgd  <= '0;
    ddr3_avl_write_req_stgd <= '0;
    ddr3_avl_size_stgd      <= '0;
  end
end

always_ff @(posedge ddr3_clk)
begin
  ddr3_avl_rdata_valid <= '0;
  ddr3_avl_rdata       <= '0;
  if(ddr3_avl_read_req_stgd)
  begin
    ddr3_avl_rdata_valid <= '1;
    ddr3_avl_rdata <= mem_dut.read({ddr3_avl_addr_stgd, 4'd0});
  end
  if(ddr3_avl_write_req_stgd)
  begin
    mem_dut.write({ddr3_avl_addr_stgd, 4'd0}, ddr3_avl_wdata_stgd[127:96], 'h8);
    mem_dut.write({ddr3_avl_addr_stgd, 4'd0}, ddr3_avl_wdata_stgd[95:64] , 'h4);
    mem_dut.write({ddr3_avl_addr_stgd, 4'd0}, ddr3_avl_wdata_stgd[63:32] , 'h2);
    mem_dut.write({ddr3_avl_addr_stgd, 4'd0}, ddr3_avl_wdata_stgd[31:0]  , 'h1);
  end
end


//Monitors
initial
begin
  forever
  begin
    nextSamplePoint();
    bus_inst_monitor.monitor(bus_inst_i.Adr,
                             bus_inst_i.Data,
                             bus_inst_i.We,
                             bus_inst_i.Sel,
                             bus_inst_i.Stb,
                             bus_inst_i.Cyc,
                             bus_inst_i.Tga,
                             bus_inst_i.Tgd,
                             bus_inst_i.Tgc,
                             
                             bus_inst_o.Ack,
                             bus_inst_o.Stall,
                             bus_inst_o.Err,
                             bus_inst_o.Rty,
                             bus_inst_o.Data,
                             bus_inst_o.Tga,
                             bus_inst_o.Tgd,
                             bus_inst_o.Tgc);
    bus_data_monitor.monitor(bus_data_i.Adr,
                            bus_data_i.Data,
                            bus_data_i.We,
                            bus_data_i.Sel,
                            bus_data_i.Stb,
                            bus_data_i.Cyc,
                            bus_data_i.Tga,
                            bus_data_i.Tgd,
                            bus_data_i.Tgc,
                            
                            bus_data_o.Ack,
                            bus_data_o.Stall,
                            bus_data_o.Err,
                            bus_data_o.Rty,
                            bus_data_o.Data,
                            bus_data_o.Tga,
                            bus_data_o.Tgd,
                            bus_data_o.Tgc);
    step();
  end
end

//===================================
// This is the UUT that we're 
// running the Unit Tests on:
// flush register + sv-riscv L1I/L1D + L2 + DDR3 interface
//===================================
wishbone_pkg::bus_req_t bus_cntl_i = '0;
wishbone_pkg::bus_rsp_t bus_cntl_o;
wishbone_pkg::dst_req_t cache_ddr3_req;
wishbone_pkg::dst_rsp_t ddr3_cache_rsp;
logic                   flush_start;
logic                   flush_done;
wishbone_pkg::bus_req_t unc_inst_req, unc_data_req;
wishbone_pkg::bus_rsp_t unc_inst_rsp, unc_data_rsp;
wishbone_pkg::dst_req_t line_inst_req, line_data_req;
wishbone_pkg::dst_rsp_t line_inst_rsp, line_data_rsp;
logic                   l1_flush_start, l1_flush_done;
logic                   l1_clean_start, l1_clean_done;
logic                   l1_inst_line_valid;
logic [127:0]           l1_inst_line_data;
riscv_pkg::l1_events_t  l1_events;
logic                   l1_busy;

// Every test address is cached; the uncached ports answer Err.
always_ff @(posedge clk)
begin
  unc_inst_rsp     <= '0;
  unc_data_rsp     <= '0;
  unc_inst_rsp.Err <= unc_inst_req.Cyc & unc_inst_req.Stb;
  unc_data_rsp.Err <= unc_data_req.Cyc & unc_data_req.Stb;
end

ddr3_cntl my_cntl (
  .clk             (clk),
  .rst             (rst),
  .flushStart      (flush_start),
  .flushDone       (flush_done),
  .bus_data_flat_i (bus_cntl_i),
  .bus_data_flat_o (bus_cntl_o)
);

riscv_cache #(
  .BASE      (32'h0000_0000),
  .BYTES     (32'h0400_0000),
  .L1I_LINES (`TB_L1I_LINES),
  .L1D_LINES (`TB_L1D_LINES)
) my_l1 (
  .clock               (clk),
  .reset               (rst),
  .fence_i             (1'b0),
  .inst_req            (bus_inst_i),
  .inst_rsp            (bus_inst_o),
  .inst_line_valid     (l1_inst_line_valid),
  .inst_line_data      (l1_inst_line_data),
  .data_req            (bus_data_i),
  .data_rsp            (bus_data_o),
  .bus_inst_req        (unc_inst_req),
  .bus_inst_rsp        (unc_inst_rsp),
  .bus_inst_line_valid (1'b0),
  .bus_inst_line_data  ('0),
  .bus_data_req        (unc_data_req),
  .bus_data_rsp        (unc_data_rsp),
  .line_inst_req       (line_inst_req),
  .line_inst_rsp       (line_inst_rsp),
  .line_data_req       (line_data_req),
  .line_data_rsp       (line_data_rsp),
  .flush_start         (l1_flush_start),
  .flush_done          (l1_flush_done),
  .clean_start         (l1_clean_start),
  .clean_first         ('0),
  .clean_last          ('0),
  .clean_done          (l1_clean_done),
  .events              (l1_events),
  .busy                (l1_busy)
);

cache_hier #(
  .L2_SETS   (`TB_L2_SETS),
  .L2_WAYS   (`TB_L2_WAYS)
) my_cache (
  .clk              (clk),
  .rst              (rst),
  .flush_start      (flush_start),
  .flush_done       (flush_done),
  .clean_start      (1'b0),
  .clean_first      ('0),
  .clean_last       ('0),
  .clean_done       (),
  .l1_flush_start   (l1_flush_start),
  .l1_flush_done    (l1_flush_done),
  .l1_clean_start   (l1_clean_start),
  .l1_clean_done    (l1_clean_done),
  .line_inst_flat_i (line_inst_req),
  .line_inst_flat_o (line_inst_rsp),
  .line_data_flat_i (line_data_req),
  .line_data_flat_o (line_data_rsp),
  .mem_flat_o       (cache_ddr3_req),
  .mem_flat_i       (ddr3_cache_rsp)
);

ddr3 my_ddr3(.*,
             .bus_flat_i (cache_ddr3_req),
             .bus_len_i  (8'd0),
             .bus_flat_o (ddr3_cache_rsp));


//===================================
// Build
//===================================
function void build();
  svunit_ut = new(name);

  //my_ddr3 = new(/* New arguments if needed */);
endfunction


//===================================
// Setup for running the Unit Tests
//===================================
task setup();
  svunit_ut.setup();
  /* Place Setup Code Here */
  fork
    reset();
    ddr3_reset();
  join

endtask


//===================================
// Here we deconstruct anything we 
// need after running the Unit Tests
//===================================
task teardown();
  svunit_ut.teardown();
  /* Place Teardown Code Here */
  step();

endtask

//Wishbone Driver
initial
  begin
  forever
    begin
    bus_inst_driver.drive(bus_inst_i.Adr,
                          bus_inst_i.Data,
                          bus_inst_i.We,
                          bus_inst_i.Sel,
                          bus_inst_i.Stb,
                          bus_inst_i.Cyc,
                          bus_inst_i.Tga,
                          bus_inst_i.Tgd,
                          bus_inst_i.Tgc,
                          bus_inst_o.Stall);
    bus_data_driver.drive(bus_data_i.Adr,
                         bus_data_i.Data,
                         bus_data_i.We,
                         bus_data_i.Sel,
                         bus_data_i.Stb,
                         bus_data_i.Cyc,
                         bus_data_i.Tga,
                         bus_data_i.Tgd,
                         bus_data_i.Tgc,
                         bus_data_o.Stall);
    step();
    end
  end

initial
  begin
  forever
    begin
    step();
    end
  end

initial
  begin
  forever
    begin
    ddr3_step();
    end
  end

task test_program(int inst_op_count, int mem_op_count);
  time  start_time;
  time  done_time;

  automatic int   inst_ops  = 0;
  automatic int   mem_ops   = 0;
  automatic logic inst_done = '0;
  automatic logic mem_done  = '0;

  //Initial addresses
  automatic logic [31:0] bus_inst_addr = 'd0;
  automatic logic [31:0] bus_data_addr  = 'd1024;

  //Keep the reset-time cache invalidation walk out of the measurement
  step();
  while(my_cache.l2.state != my_cache.l2.S_IDLE || l1_busy)
    step();

  //Set test mem to dut mem
  foreach(mem_dut.mem[i])
  begin
    mem_tst.mem[i] = mem_dut.mem[i];
  end

  //Generate inst ops
  for(int i = 0; i < inst_op_count; i++)
  begin
    if($urandom_range(25,0) == 0 || bus_inst_addr >= 'd508)
      bus_inst_addr = $urandom_range(508,0);
    else
      bus_inst_addr += 4;

    inst_ops++;
    bus_inst_driver.read(bus_inst_addr);
  end

  //Generate mem ops
  for(int i = 0; i < mem_op_count; i++)
  begin
    if($urandom_range(10,0) == 0 || bus_data_addr >= 'd4092)
      bus_data_addr = $urandom_range(4092,1024);
    else
      bus_data_addr += 4;

    if($urandom_range(1,0)>0)
    begin
      mem_ops++;
      bus_data_driver.write(bus_data_addr,$urandom());//{32{i[2]^i[0]}});
    end
    else
    begin
      mem_ops++;
      bus_data_driver.read(bus_data_addr);
    end
  end

  start_time = $time;
  while(bus_inst_driver.requests_queued() |
        bus_data_driver.requests_queued() |
        bus_inst_monitor.responses_queued() |
        bus_data_monitor.responses_queued())
  begin

    step();

    if(($time/20)%1000 == 0)
    begin
      $display("INFO:  [%1t][%s]: Queues - Inst_Drv:%5d Inst_Mon:%5d Mem_Drv:%5d Mem_Mon:%5d", 
        $time, name, 
        bus_inst_driver.requests_queued(),
        bus_inst_monitor.responses_queued(),
        bus_data_driver.requests_queued(),
        bus_data_monitor.responses_queued() );
    end

    if(~inst_done &
       bus_inst_driver.requests_queued()==0 &
       bus_inst_monitor.responses_queued()==0)
    begin
      inst_done = '1;
      done_time = $time;
    end

    if(~mem_done &
       bus_data_driver.requests_queued()==0 &
       bus_data_monitor.responses_queued()==0)
    begin
      mem_done = '1;
      done_time = $time;
    end
  end
  step(100);
  $display("%1dops/%1dcycles = %fops/cycle", (inst_op_count+mem_op_count), (done_time-start_time)/20, (inst_op_count+mem_op_count)/real'((done_time-start_time)/20));
  $display("%1dcycles/%1dops = %fcycle/op", (done_time-start_time)/20,   (inst_op_count+mem_op_count), (done_time-start_time)/20/real'(inst_op_count+mem_op_count));
endtask


// Copy the DUT's DDR3 contents for [lo, hi) into the reference memory, so the
// reference starts from what the caches will see after reset.
task sync_mem(logic [31:0] lo, logic [31:0] hi);
  for(logic [31:0] a = lo; a < hi; a += 16)
    mem_tst.mem[a[25:4]] = mem_dut.mem[a[25:4]];
endtask

// Wait until every queued request has been issued and answered.
task drain();
  while(bus_inst_driver.requests_queued() |
        bus_data_driver.requests_queued() |
        bus_inst_monitor.responses_queued() |
        bus_data_monitor.responses_queued())
    step();
  step(10);
endtask

// Write 1 to the DDR3CNTL flush register (big-endian bit 0) and wait for its
// Ack, then let the DDR3 model finish the write-backs.
task flush();
  bus_cntl_i      = '0;
  bus_cntl_i.Cyc  = '1;
  bus_cntl_i.Stb  = '1;
  bus_cntl_i.We   = '1;
  bus_cntl_i.Sel  = 'hF;
  bus_cntl_i.Data = 32'h0100_0000;
  step();
  bus_cntl_i.Stb  = '0;
  while(!bus_cntl_o.Ack)
    step();
  bus_cntl_i = '0;
  step(MEM_CYC_DELAY);
endtask

// After a flush, DDR3 itself must hold exactly the reference contents.
task check_backing(logic [31:0] lo, logic [31:0] hi);
  automatic int errors = 0;
  for(logic [31:0] a = lo; a < hi; a += 16)
    if(mem_dut.mem[a[25:4]] !== mem_tst.mem[a[25:4]])
    begin
      if(errors < 10)
        $display("INFO:  [%1t][%s]: Error: DDR3 line 0x%08X = 0x%032X, expected 0x%032X",
                 $time, name, a, mem_dut.mem[a[25:4]], mem_tst.mem[a[25:4]]);
      errors++;
    end
  if(errors) $display("INFO:  [%1t][%s]: Error: %0d DDR3 lines differ after flush", $time, name, errors);
  `FAIL_IF(errors != 0);
endtask

function automatic logic [3:0] random_sel();
  case($urandom_range(3,0))
    0:       return 4'hF;
    1:       return 4'h1 << $urandom_range(3,0);
    2:       return $urandom_range(1,0) ? 4'h3 : 4'hC;
    default: return 4'hF;
  endcase
endfunction

// Random instruction reads over [inst_lo, inst_hi) and data reads/writes
// (with random byte selects) over [data_lo, data_hi), checked against the
// reference memory as they complete. Addresses mostly walk sequentially with
// random jumps, so lines are reused, evicted, and refilled.
task test_random(int inst_ops, int data_ops,
                 logic [31:0] inst_lo, logic [31:0] inst_hi,
                 logic [31:0] data_lo, logic [31:0] data_hi);
  automatic logic [31:0] ia = inst_lo;
  automatic logic [31:0] da = data_lo;
  for(int i = 0; i < inst_ops; i++)
  begin
    if($urandom_range(15,0) == 0 || ia + 4 >= inst_hi)
      ia = inst_lo + ($urandom_range((inst_hi-inst_lo)/4-1, 0) * 4);
    else
      ia += 4;
    bus_inst_driver.read(ia);
  end
  for(int i = 0; i < data_ops; i++)
  begin
    if($urandom_range(7,0) == 0 || da + 4 >= data_hi)
      da = data_lo + ($urandom_range((data_hi-data_lo)/4-1, 0) * 4);
    else
      da += 4;
    if($urandom_range(1,0))
      bus_data_driver.write(da, $urandom(), random_sel());
    else
      bus_data_driver.read(da);
  end
  drain();
endtask
