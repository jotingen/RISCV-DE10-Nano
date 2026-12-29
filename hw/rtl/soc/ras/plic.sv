// Platform-level interrupt controller with the SiFive register layout used by the
// Linux/OpenSBI "sifive,plic-1.0.0" driver. Context c is hart 0 M-mode for c = 0
// and hart 0 S-mode for c = 1:
//
//   0x000004 + 4*(id-1)            source priority (0 = never interrupts)
//   0x001000                       pending bitmap (read-only)
//   0x002000 + 0x80*c              context c enable bitmap
//   0x200000 + 0x1000*c            context c priority threshold
//   0x200004 + 0x1000*c            context c claim (read) / complete (write)
//
// Sources 1..NSRC are level-triggered: a gateway forwards a request while the source
// is high and is closed from claim until complete, whichever context claims it.
// Single-cycle Wishbone slave on native (little-endian) byte lanes; reserved
// offsets read as zero.
module plic #(
  parameter int NSRC = 7,
  parameter int NCTX = 2,
  parameter int PRIO_BITS = 3
) (
  input logic clock,
  input logic reset,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  input logic [NSRC:1] src,
  output logic [NCTX-1:0] irq
);
  localparam logic [25:0] PENDING = 26'h001000;
  localparam logic [25:0] ENABLE = 26'h002000;
  localparam logic [25:0] THRESHOLD = 26'h200000;
  localparam logic [25:0] CLAIM = 26'h200004;

  logic [PRIO_BITS-1:0] prio [NSRC:1];
  logic [PRIO_BITS-1:0] threshold [NCTX];
  logic [NSRC:1] enable [NCTX];
  logic [31:0] best_id [NCTX];
  logic [PRIO_BITS-1:0] best_prio;
  logic [NCTX-1:0] irq_next;
  logic [NSRC:1] pending, claimed, claim_mask, complete_mask;
  logic [25:0] offset;
  logic [31:0] read_data, id_written;
  logic access, write;

  function automatic logic [31:0] merge(
    input logic [31:0] old,
    input logic [31:0] value,
    input logic [3:0] sel
  );
    for (int i = 0; i < 4; i++) if (sel[i]) old[8*i+:8] = value[8*i+:8];
    return old;
  endfunction

  always_comb begin
    access = bus_req.Cyc && bus_req.Stb;
    write = access && bus_req.We;
    offset = {bus_req.Adr[25:2], 2'b00};
    id_written = merge('0, bus_req.Data, bus_req.Sel);
    claim_mask = '0;
    complete_mask = '0;
    read_data = '0;
    if (offset == PENDING) read_data = 32'({pending, 1'b0});
    for (int i = 1; i <= NSRC; i++)
      if (offset == 26'(4 * i)) read_data = 32'(prio[i]);

    for (int c = 0; c < NCTX; c++) begin
      // Highest priority enabled pending source; the lowest ID wins ties.
      best_id[c] = '0;
      best_prio = '0;
      for (int i = NSRC; i >= 1; i--) begin
        if (pending[i] && enable[c][i] && prio[i] != 0 && prio[i] >= best_prio) begin
          best_id[c] = 32'(i);
          best_prio = prio[i];
        end
      end
      irq_next[c] = best_id[c] != 0 && best_prio > threshold[c];

      if (offset == ENABLE + 26'(c * 'h80)) read_data = 32'({enable[c], 1'b0});
      if (offset == THRESHOLD + 26'(c * 'h1000)) read_data = 32'(threshold[c]);
      if (offset == CLAIM + 26'(c * 'h1000)) begin
        read_data = best_id[c];
        for (int i = 1; i <= NSRC; i++) begin
          if (access && !bus_req.We && best_id[c] == 32'(i)) claim_mask[i] = 1'b1;
          if (write && id_written == 32'(i)) complete_mask[i] = 1'b1;
        end
      end
    end
  end

  always_ff @(posedge clock) begin
    if (reset) begin
      for (int i = 1; i <= NSRC; i++) prio[i] <= '0;
      for (int c = 0; c < NCTX; c++) begin
        threshold[c] <= '0;
        enable[c] <= '0;
      end
      pending <= '0;
      claimed <= '0;
      bus_rsp <= '0;
      irq <= '0;
    end else begin
      bus_rsp <= '0;
      // Registered so the priority compare does not reach the core's interrupt
      // and dispatch logic in the same cycle.
      irq <= irq_next;
      if (access) begin
        bus_rsp.Ack <= 1'b1;
        bus_rsp.Data <= read_data;
      end

      pending <= (pending & ~claim_mask) | (src & ~claimed & ~claim_mask);
      claimed <= (claimed | claim_mask) & ~complete_mask;

      if (write) begin
        for (int c = 0; c < NCTX; c++) begin
          if (offset == ENABLE + 26'(c * 'h80))
            enable[c] <= NSRC'(merge(32'({enable[c], 1'b0}), bus_req.Data, bus_req.Sel) >> 1);
          if (offset == THRESHOLD + 26'(c * 'h1000))
            threshold[c] <= PRIO_BITS'(merge('0, bus_req.Data, bus_req.Sel));
        end
        for (int i = 1; i <= NSRC; i++)
          if (offset == 26'(4 * i)) prio[i] <= PRIO_BITS'(merge('0, bus_req.Data, bus_req.Sel));
      end
    end
  end
endmodule
