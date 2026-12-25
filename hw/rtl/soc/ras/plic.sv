// Platform-level interrupt controller with the SiFive register layout used by the
// Linux/OpenSBI "sifive,plic-1.0.0" driver, for a single context (hart 0 M-mode):
//
//   0x000004 + 4*(id-1)  source priority (0 = never interrupts)
//   0x001000             pending bitmap (read-only)
//   0x002000             context 0 enable bitmap
//   0x200000             context 0 priority threshold
//   0x200004             context 0 claim (read) / complete (write)
//
// Sources 1..NSRC are level-triggered: a gateway forwards a request while the source
// is high and is closed from claim until complete. Single-cycle Wishbone slave on
// native (little-endian) byte lanes; reserved offsets read as zero.
module plic #(
  parameter int NSRC = 7,
  parameter int PRIO_BITS = 3
) (
  input logic clock,
  input logic reset,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  input logic [NSRC:1] src,
  output logic irq
);
  localparam logic [25:0] PENDING = 26'h001000;
  localparam logic [25:0] ENABLE = 26'h002000;
  localparam logic [25:0] THRESHOLD = 26'h200000;
  localparam logic [25:0] CLAIM = 26'h200004;

  logic [PRIO_BITS-1:0] prio [NSRC:1];
  logic [PRIO_BITS-1:0] threshold, best_prio;
  logic [NSRC:1] pending, enable, claimed, claim_mask, complete_mask;
  logic [31:0] best_id;
  logic [25:0] offset;
  logic [31:0] read_data, id_written;
  logic access, write, claim, complete;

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

    // Highest priority enabled pending source; the lowest ID wins ties.
    best_id = '0;
    best_prio = '0;
    for (int i = NSRC; i >= 1; i--) begin
      if (pending[i] && enable[i] && prio[i] != 0 && prio[i] >= best_prio) begin
        best_id = 32'(i);
        best_prio = prio[i];
      end
    end
    irq = best_id != 0 && best_prio > threshold;

    claim = access && !bus_req.We && offset == CLAIM;
    complete = write && offset == CLAIM;
    id_written = merge('0, bus_req.Data, bus_req.Sel);
    for (int i = 1; i <= NSRC; i++) begin
      claim_mask[i] = claim && best_id == 32'(i);
      complete_mask[i] = complete && id_written == 32'(i);
    end

    read_data = '0;
    if (offset == PENDING) read_data = 32'({pending, 1'b0});
    else if (offset == ENABLE) read_data = 32'({enable, 1'b0});
    else if (offset == THRESHOLD) read_data = 32'(threshold);
    else if (offset == CLAIM) read_data = best_id;
    else
      for (int i = 1; i <= NSRC; i++)
        if (offset == 26'(4 * i)) read_data = 32'(prio[i]);
  end

  always_ff @(posedge clock) begin
    if (reset) begin
      for (int i = 1; i <= NSRC; i++) prio[i] <= '0;
      threshold <= '0;
      pending <= '0;
      enable <= '0;
      claimed <= '0;
      bus_rsp <= '0;
    end else begin
      bus_rsp <= '0;
      if (access) begin
        bus_rsp.Ack <= 1'b1;
        bus_rsp.Data <= read_data;
      end

      pending <= (pending & ~claim_mask) | (src & ~claimed & ~claim_mask);
      claimed <= (claimed | claim_mask) & ~complete_mask;

      if (write) begin
        if (offset == ENABLE) enable <= NSRC'(merge(32'({enable, 1'b0}), bus_req.Data, bus_req.Sel) >> 1);
        if (offset == THRESHOLD) threshold <= PRIO_BITS'(merge('0, bus_req.Data, bus_req.Sel));
        for (int i = 1; i <= NSRC; i++)
          if (offset == 26'(4 * i)) prio[i] <= PRIO_BITS'(merge('0, bus_req.Data, bus_req.Sel));
      end
    end
  end
endmodule
