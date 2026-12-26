// wb_cdc bridge: random pipelined reads and posted writes from the slave
// (core) side against a randomly stalling, randomly delayed memory on the
// master (peripheral) side, at several clock ratios. Every read must return
// the data of all writes accepted before it, in order, and reads from the
// error region must come back as Err.
`include "svunit_defines.svh"
`include "hw/rtl/soc/wishbone_pkg.sv"
`include "hw/rtl/prim/bit_sync.sv"
`include "hw/rtl/prim/async_fifo.sv"
`include "hw/rtl/prim/wb_cdc.sv"

module wb_cdc_unit_test;
  import svunit_pkg::svunit_testcase;

  string name = "wb_cdc_ut";
  svunit_testcase svunit_ut;

  int s_hp = 8;
  int m_hp = 10;
  logic s_clk = 1'b0, m_clk = 1'b0;
  logic s_rst, m_rst;
  initial forever #(s_hp) s_clk = ~s_clk;
  initial begin #3; forever #(m_hp) m_clk = ~m_clk; end

  wishbone_pkg::bus_req_t s_req, m_req;
  wishbone_pkg::bus_rsp_t s_rsp, m_rsp;

  wb_cdc dut (.*);

  // Far-side memory: word index Adr[7:2]; Adr[8] set terminates with Err.
  logic [31:0] mem [64];
  logic        busy;
  int          delay;
  wishbone_pkg::bus_req_t cur;
  int          protocol_errors;

  always @(posedge m_clk) begin
    m_rsp       <= '0;
    m_rsp.Data  <= $urandom;
    m_rsp.Stall <= ($urandom % 3) == 0;
    if (m_rst) begin
      busy <= 1'b0;
    end else begin
      if (m_req.Cyc && m_req.Stb && !m_rsp.Stall) begin
        if (busy) protocol_errors++;
        busy  <= 1'b1;
        cur   <= m_req;
        delay <= $urandom % 4;
      end
      if (m_req.Stb && !m_req.Cyc) protocol_errors++;
      if (busy) begin
        if (delay != 0) delay <= delay - 1;
        else begin
          busy <= 1'b0;
          if (cur.Adr[8]) m_rsp.Err <= 1'b1;
          else begin
            m_rsp.Ack <= 1'b1;
            if (cur.We) begin
              for (int b = 0; b < 4; b++)
                if (cur.Sel[b]) mem[cur.Adr[7:2]][8*b +: 8] <= cur.Data[8*b +: 8];
            end else m_rsp.Data <= mem[cur.Adr[7:2]];
          end
        end
      end
    end
  end

  function void build();
    svunit_ut = new(name);
  endfunction

  task setup();
    svunit_ut.setup();
    s_req = '0;
    s_rst = 1'b1;
    m_rst = 1'b1;
    protocol_errors = 0;
    foreach (mem[i]) mem[i] = $urandom;
    repeat (8) @(posedge m_clk);
    repeat (8) @(posedge s_clk);
    m_rst = 1'b0;
    @(posedge s_clk);
    s_rst = 1'b0;
  endtask

  task teardown();
    svunit_ut.teardown();
  endtask

  typedef struct {
    logic        err;
    logic        read;
    logic [31:0] data;
    logic [3:0]  tgc;
  } exp_t;

  // Drives n random requests from the slave side and checks every response.
  // Requests change just after each s_clk rising edge; handshakes and
  // responses are sampled on the falling edge.
  task automatic traffic(int n, output int errors);
    logic [31:0] ref_mem [64];
    exp_t exp[$];
    int issued = 0;
    int cycles = 0;
    logic acc;
    errors = 0;
    foreach (ref_mem[i]) ref_mem[i] = mem[i];
    @(posedge s_clk); #1;
    s_req.Cyc = 1'b1;
    while ((issued < n || exp.size() != 0) && cycles < 200*n) begin
      @(negedge s_clk);
      cycles++;
      if (s_rsp.Ack || s_rsp.Err || s_rsp.Rty) begin
        if (exp.size() == 0) begin
          errors++;
          $display("unexpected termination at %0t", $time);
        end else begin
          exp_t e = exp.pop_front();
          if (s_rsp.Rty || s_rsp.Err != e.err || s_rsp.Ack == e.err ||
              s_rsp.Tgc != e.tgc || (e.read && !e.err && s_rsp.Data != e.data)) begin
            errors++;
            $display("mismatch at %0t: Ack %b Err %b Rty %b Data %h Tgc %h, expected err %b data %h tgc %h",
                     $time, s_rsp.Ack, s_rsp.Err, s_rsp.Rty, s_rsp.Data, s_rsp.Tgc, e.err, e.data, e.tgc);
          end
        end
      end
      acc = s_req.Stb && !s_rsp.Stall;
      @(posedge s_clk); #1;
      if (acc) begin
        exp_t e;
        e.err  = s_req.Adr[8] && !s_req.We;
        e.read = !s_req.We;
        e.tgc  = s_req.Tgc;
        e.data = ref_mem[s_req.Adr[7:2]];
        if (s_req.We && !s_req.Adr[8])
          for (int b = 0; b < 4; b++)
            if (s_req.Sel[b]) ref_mem[s_req.Adr[7:2]][8*b +: 8] = s_req.Data[8*b +: 8];
        exp.push_back(e);
        issued++;
        s_req.Stb = 1'b0;
      end
      if (!s_req.Stb && issued < n && ($urandom % 4) != 0) begin
        s_req.Stb  = 1'b1;
        s_req.We   = $urandom % 2;
        s_req.Adr  = {23'b0, ($urandom % 16) == 0, 6'($urandom), 2'b00};
        s_req.Sel  = s_req.We ? 4'($urandom) : 4'hF;
        s_req.Data = $urandom;
        s_req.Tgc  = 4'($urandom);
      end
    end
    s_req = '0;
    if (issued != n || exp.size() != 0) begin
      errors++;
      $display("timeout: issued %0d of %0d, %0d responses outstanding", issued, n, exp.size());
    end
    errors += protocol_errors;
  endtask

  `SVUNIT_TESTS_BEGIN

  // Slave (core) side faster than the far side: 62.5MHz vs 50MHz, close to the board.
  `SVTEST(FAST_SLAVE_SIDE)
  int errors;
  traffic(5000, errors);
  `FAIL_UNLESS(errors == 0);
  `SVTEST_END

  `SVTEST(SLOW_SLAVE_SIDE)
  int errors;
  s_hp = 23;
  traffic(3000, errors);
  s_hp = 8;
  `FAIL_UNLESS(errors == 0);
  `SVTEST_END

  `SVTEST(SAME_FREQUENCY)
  int errors;
  s_hp = 10;
  traffic(3000, errors);
  s_hp = 8;
  `FAIL_UNLESS(errors == 0);
  `SVTEST_END

  `SVUNIT_TESTS_END

endmodule
