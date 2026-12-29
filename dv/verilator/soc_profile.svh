// EXU accounting follows sv-riscv's dv/tb/riscv_tests_tb.sv +profile monitor.
`define EXU riscv.cpu.riscv_exu
`define XS riscv.cpu.riscv_exu.exec_stage
// Core-side Wishbone ports, in front of the core's L1s.
`define CDREQ riscv.cpu.core_data_req
`define CDRSP riscv.cpu.core_data_rsp
`define CIREQ riscv.cpu.core_inst_req
`define CIRSP riscv.cpu.core_inst_rsp

typedef enum int {
    P_CYCLES, P_INSTRET,
    D_ALU, D_BRANCH, D_SYSTEM, D_LSU, D_MD,
    S_FRONTEND, S_HW_IRQ, S_ROB_FULL, S_CONTROL, S_SPEC_BLOCK, S_FREE_LIST, S_IQ_FULL,
    S_ORDERED_SLOT, S_SYSTEM_DRAIN, S_OTHER,
    O_LANE, O_SPEC, O_UNIT_BUSY, O_MEM_QUEUE, O_OPERANDS,
    U_LSU_BUSY, U_MD_BUSY, U_ALU_ISSUE,
    F_FLUSH, F_REFILL, F_STEADY, F_FETCH_REQ, F_FETCH_ACK, F_BRANCH, F_BRANCH_MISS,
    P_READY_0, P_READY_1, P_READY_2, P_READY_3_PLUS, P_IQ_BACKLOG,
    L1D_RD_HIT, L1D_RD_MISS, L1D_WR_HIT, L1D_WR_MISS, L1D_VICTIM_WB, L1D_FILLS, L1D_FILL_CYCLES,
    L1D_VICTIM_CYCLES, L1D_CLEAN_WB, L1D_CLEAN_CYCLES, L1D_CLEAN_STALL,
    L1I_HIT, L1I_MISS, L1I_FILLS, L1I_FILL_CYCLES,
    ARB_CPU_REQ, ARB_CPU_BUSY, ARB_DISPLAY_BUSY, ARB_CPU_BLOCK_DISPLAY, ARB_CPU_BLOCK_DDR,
    H_RETIRE, H_FRONTEND, H_MISPREDICT, H_FLUSH, H_MEM_BUS, H_MEM_WALK, H_MEM_LSU, H_MEM_ISSUE,
    H_DIV, H_MUL, H_ALU, H_CTL, H_OTHER,
    MQ_BLOCK_SERIAL_BUS, MQ_BLOCK_SERIAL_START, MQ_FULL_WAIT_ROB,
    B_COND, B_JAL, B_INDIRECT, B_RETURN, B_MISS_COND, B_MISS_JAL, B_MISS_INDIRECT, B_MISS_RETURN,
    B_MISPRED_FLUSH, B_REFILL_CYCLES,
    BUS_DATA_ABORT, BUS_FETCH_ABORT, MARKERS,
    // H_MEM_ISSUE split by cause; the parts sum to H_MEM_ISSUE.
    H_MEM_ISSUE_PRE, H_MEM_ISSUE_START, H_MEM_ISSUE_SB_ORDER, H_MEM_ISSUE_DRAIN,
    H_MEM_ISSUE_SB_FULL, H_MEM_ISSUE_COMPLETE, H_MEM_ISSUE_OTHER,
    SB_ACCEPT, SB_DRAINS, SB_DRAIN_CYCLES, SB_FULL_CYCLES, MEM_FORWARD,
    SB_OCC_0, SB_OCC_1, SB_OCC_2, SB_OCC_3, SB_OCC_4_PLUS,
    MQ_OCC_0, MQ_OCC_1, MQ_OCC_2, MQ_OCC_3, MQ_OCC_4_PLUS,
    L2_I_HIT, L2_I_MISS, L2_D_RD_HIT, L2_D_RD_MISS, L2_D_WR_HIT, L2_D_WR_MISS,
    L2_VICTIM_WB, L2_FILL_CYCLES, L2_WB_CYCLES,
    // Core L1 Stall cycles, and data requests outstanding at the core port per cycle.
    L1D_STALL, L1I_STALL, DBUS_OUT_0, DBUS_OUT_1, DBUS_OUT_2, DBUS_OUT_3_PLUS,
    // Part of H_MEM_ISSUE: an early (cacheable) load or forward in flight for the head.
    H_MEM_ISSUE_EARLY,
    P_SCALAR_END
} profile_counter_t;

// Latency blocks: {count, total cycles, 9 buckets: 1, 2, 3-4, 5-8, ..., 65-128, 129+}.
// Data requests use one block per class (load, store, AMO/LR/SC, PTW) and region
// (DDR, ROM/SRAM, framebuffer, MMIO), followed by blocks for fetch requests,
// L1D line requests to the L2, L2 line requests to DDR3, and the
// dispatch-to-retire time of loads and of stores.
localparam int P_LAT_BLOCK = 11;
localparam int P_MEM = int'(P_SCALAR_END);
localparam int P_FETCH = P_MEM + 16 * P_LAT_BLOCK;
localparam int P_L1D_LINE = P_FETCH + P_LAT_BLOCK;
localparam int P_DDR_LINE = P_L1D_LINE + P_LAT_BLOCK;
localparam int P_LIFE_LOAD = P_DDR_LINE + P_LAT_BLOCK;
localparam int P_LIFE_STORE = P_LIFE_LOAD + P_LAT_BLOCK;
localparam int P_TOTAL = P_LIFE_STORE + P_LAT_BLOCK;
// soc_runner.cpp mirrors this layout.
initial if ($size(sim_profile) != P_TOTAL) $fatal(1, "sim_profile must have %0d entries", P_TOTAL);

// Firmware writes {PROFILE_MARKER_TAG, code} to an unused word of the LED block,
// which acks and ignores it on hardware. No driver touches this address, and
// the tag rejects stray writes.
localparam logic [31:0] PROFILE_MARKER_ADDR = 32'hC000_FFFC;
localparam logic [23:0] PROFILE_MARKER_TAG = 24'h50524F;  // "PRO"
// Before each framebuffer submit, firmware writes {PROFILE_TIC_TAG, gametic[23:0]}
// to the neighbouring word; frame sections report the latest value.
localparam logic [31:0] PROFILE_TIC_ADDR = 32'hC000_FFF8;
localparam logic [7:0] PROFILE_TIC_TAG = 8'h47;  // "G"
// l2_cache state encoding.
localparam logic [2:0] L1_LOOKUP = 3'd1, L1_WB = 3'd2, L1_FILL = 3'd3;
// Per-ROB-entry kinds captured at dispatch.
localparam logic [2:0] K_ALU = 0, K_CTL = 1, K_LSU = 2, K_MUL = 3, K_DIV = 4;
localparam logic [2:0] BR_NONE = 0, BR_COND = 1, BR_JAL = 2, BR_INDIRECT = 3, BR_RETURN = 4;

logic profile_refilling = 0, profile_mispred_refill = 0, profile_flush_refill = 0;
logic [2:0] profile_kind [64];
logic [2:0] profile_branch [64];
bit [63:0] profile_now = 0;
logic profile_fb_valid = 0;
logic [31:0] profile_fb_lo, profile_fb_hi;
// Requests accepted at the core's pipelined data and fetch ports, answered in order.
localparam int PROFILE_BUS_FIFO = 16;
int profile_dbus_count = 0, profile_fbus_count = 0;
int profile_dbus_block [PROFILE_BUS_FIFO];
bit [63:0] profile_dbus_start [PROFILE_BUS_FIFO], profile_fbus_start [PROFILE_BUS_FIFO];
logic profile_l1d_busy = 0, profile_ddr_busy = 0;
bit [63:0] profile_l1d_start, profile_ddr_start;
bit [63:0] profile_dispatched [64];
logic profile_store [64];

always_ff @(posedge clk) begin
    if (rst) sim_marker <= 0;
    else sim_marker <= cpu_data_req.Cyc && cpu_data_req.Stb && cpu_data_req.We
                       && !cpu_data_rsp.Stall && cpu_data_req.Adr == PROFILE_MARKER_ADDR
                       && cpu_data_req.Data[31:8] == PROFILE_MARKER_TAG
                       ? cpu_data_req.Data[7:0] : 8'd0;
    if (rst) sim_gametic <= '1;
    else if (cpu_data_req.Cyc && cpu_data_req.Stb && cpu_data_req.We && !cpu_data_rsp.Stall
             && cpu_data_req.Adr == PROFILE_TIC_ADDR && cpu_data_req.Data[31:24] == PROFILE_TIC_TAG)
        sim_gametic <= {8'd0, cpu_data_req.Data[23:0]};
    if (cpu_rvfi_valid[0]) begin
        sim_last_pc <= cpu_rvfi[0].pc_rdata;
        sim_next_pc <= cpu_rvfi[0].pc_wdata;
    end
end

assign sim_params[0] = 32'(riscv.cpu.RAM_BYTES);
assign sim_params[1] = 32'(riscv.cpu.FETCH_LINES);
assign sim_params[2] = 32'(riscv.cpu.ALU_UNITS);
assign sim_params[3] = 32'(riscv.cpu.PREDICT_BRANCHES);
assign sim_params[4] = 32'(riscv.cpu.BUS_TIMEOUT);
assign sim_params[5] = 32'(`EXU.ROB_DEPTH);
assign sim_params[6] = 32'(`EXU.IQ_DEPTH);
assign sim_params[7] = 32'(`EXU.exec_stage.MEM_DEPTH);
assign sim_params[8] = 32'(riscv.cpu.STORE_BUFFER_BASE);
assign sim_params[9] = 32'(riscv.cpu.STORE_BUFFER_BYTES);
assign sim_params[10] = 32'(riscv.cpu.STORE_BUFFER_DEPTH);
assign sim_params[11] = 32'(riscv.cpu.CACHE_BASE);
assign sim_params[12] = 32'(riscv.cpu.CACHE_BYTES);
assign sim_params[13] = 32'(riscv.cpu.L1I_LINES);
assign sim_params[14] = 32'(riscv.cpu.L1D_LINES);

function automatic int profile_region(input logic [31:0] adr);
    if (adr < 32'h0001_0000) return 1;
    if (adr >= 32'h1000_0000 && adr < 32'h1400_0000)
        return profile_fb_valid && adr >= profile_fb_lo && adr <= profile_fb_hi ? 2 : 0;
    return 3;
endfunction

task automatic profile_latency(input int base, input bit [63:0] start);
    bit [63:0] latency;
    int bucket;
    latency = profile_now > start ? profile_now - start : 1;
    bucket = 0;
    for (bit [63:0] t = 1; t < latency && bucket < 8; t = t << 1) bucket++;
    sim_profile[base]++;
    sim_profile[base + 1] += latency;
    sim_profile[base + 2 + bucket]++;
endtask

// Why a memory op at the ROB head has not started on the bus.
function automatic profile_counter_t profile_issue_cause();
    if (`XS.head_ram_inflight) return H_MEM_ISSUE_EARLY;
    if (`XS.head_mem_queued) begin
        if (`XS.mem_queue[0].ram_load) return H_MEM_ISSUE_START;  // Early read not yet issued.
        if (`XS.mem_queue[0].sb_store)
            return int'(`XS.sb_count) == `XS.SB_DEPTH ? H_MEM_ISSUE_SB_FULL : H_MEM_ISSUE_OTHER;
        if (!`XS.serial_clear) return H_MEM_ISSUE_SB_ORDER;    // Waiting for buffered stores.
        if (!`XS.drain_idle || `XS.drain_claim) return H_MEM_ISSUE_DRAIN;  // Bus held by a drain.
        if (`XS.serial_want) return H_MEM_ISSUE_START;
        return H_MEM_ISSUE_OTHER;
    end
    // Accepted into the store buffer, waiting for its completion slot.
    if (`XS.sb_done_valid && `XS.sb_done_entry.tag == `EXU.head) return H_MEM_ISSUE_COMPLETE;
    return H_MEM_ISSUE_PRE;  // Still in the ordered lane, not yet in the memory queue.
endfunction

function automatic logic profile_available(input int src);
    logic available;
    available = `EXU.prf_ready[src];
    for (int u = 0; u < `EXU.ALU_UNITS; u++)
        available |= `EXU.issue_stage.early_valid[u]
                     && int'(`EXU.issue_stage.early_pd[u]) == src;
    return available;
endfunction

always @(posedge clk) begin
    if (rst) profile_refilling = 0;
    if (sim_profile_enable && !rst) begin
        int ready;
        sim_profile[P_CYCLES]++;
        if (riscv.cpu.retire) sim_profile[P_INSTRET]++;
        if (`EXU.dispatch) begin
            if (`EXU.is_branch) sim_profile[D_BRANCH]++;
            else if (`EXU.alu_supported) sim_profile[D_ALU]++;
            else if (`EXU.ctl_supported) sim_profile[D_SYSTEM]++;
            else if (`EXU.lsu_supported) sim_profile[D_LSU]++;
            else sim_profile[D_MD]++;
        end else if (!`EXU.idu_vld) sim_profile[S_FRONTEND]++;
        else if (`EXU.int_pending || `EXU.hw_ras.valid || `EXU.irq_block) sim_profile[S_HW_IRQ]++;
        else if (`EXU.rob_full) sim_profile[S_ROB_FULL]++;
        else if (`EXU.control_pending) sim_profile[S_CONTROL]++;
        else if (`EXU.spec_block || `EXU.lost_block
                 || `EXU.branch_mispred_pending) sim_profile[S_SPEC_BLOCK]++;
        else if (`EXU.idu.rd != 0 && !`EXU.alloc_valid) sim_profile[S_FREE_LIST]++;
        else if (`EXU.alu_supported) sim_profile[S_IQ_FULL]++;
        else if (!`EXU.ordered_ready) sim_profile[S_ORDERED_SLOT]++;
        else if (`EXU.is_system) sim_profile[S_SYSTEM_DRAIN]++;
        else sim_profile[S_OTHER]++;

        if (`EXU.ordered_pending && !`EXU.issue_stage.select_valid[`EXU.ORDERED_LANE]) begin
            if (`EXU.read_valid[`EXU.ORDERED_LANE] || `EXU.exec_valid[`EXU.ORDERED_LANE]) begin
                if (`EXU.ordered.unit_sel != 2) sim_profile[O_LANE]++;
                else if (!`EXU.mem_ready) sim_profile[O_MEM_QUEUE]++;
                else sim_profile[O_OPERANDS]++;
            end else if (`EXU.ordered.unit_sel == 2 && !`EXU.mem_ready) sim_profile[O_MEM_QUEUE]++;
            else if (`EXU.ordered.unit_sel == 3 && `EXU.md_free == 0) sim_profile[O_UNIT_BUSY]++;
            else if (`EXU.spec_valid || `EXU.spec_block || `EXU.mem_fault_valid
                     || (`EXU.ordered.unit_sel == 1 && `EXU.mem_pending)) sim_profile[O_SPEC]++;
            else sim_profile[O_OPERANDS]++;
        end
        if (`EXU.mem_pending) sim_profile[U_LSU_BUSY]++;
        if (`EXU.md_busy != 0) sim_profile[U_MD_BUSY]++;
        if (`EXU.alu_vld != 0) sim_profile[U_ALU_ISSUE]++;
        if (`EXU.flush) begin
            sim_profile[F_FLUSH]++;
            profile_refilling = 1;
        end else if (`EXU.dispatch) profile_refilling = 0;
        if (!`EXU.dispatch && !`EXU.idu_vld && !`EXU.flush) begin
            if (profile_refilling) sim_profile[F_REFILL]++; else sim_profile[F_STEADY]++;
        end
        if (`CIREQ.Cyc && `CIREQ.Stb && !`CIRSP.Stall) sim_profile[F_FETCH_REQ]++;
        if (`CIRSP.Ack) sim_profile[F_FETCH_ACK]++;
        for (int u = 0; u < `EXU.ALU_UNITS; u++) begin
            if (`EXU.alu_branch_valid[u]) begin
                sim_profile[F_BRANCH]++;
                if (`EXU.alu_branch_mispred[u]) sim_profile[F_BRANCH_MISS]++;
            end
        end

        // Caches and the DDR3 arbiter.
        // Core L1 events (riscv_pkg::l1_events_t).
        if (cpu_l1_events.d.rd_hit) sim_profile[L1D_RD_HIT]++;
        if (cpu_l1_events.d.rd_miss) sim_profile[L1D_RD_MISS]++;
        if (cpu_l1_events.d.wr_hit) sim_profile[L1D_WR_HIT]++;
        if (cpu_l1_events.d.wr_miss) sim_profile[L1D_WR_MISS]++;
        if (cpu_l1_events.d.victim_wb) sim_profile[L1D_VICTIM_WB]++;
        if (cpu_l1_events.d.fill) sim_profile[L1D_FILLS]++;
        if (cpu_l1_events.d.fill_busy) sim_profile[L1D_FILL_CYCLES]++;
        if (cpu_l1_events.d.victim_busy) sim_profile[L1D_VICTIM_CYCLES]++;
        if (cpu_l1_events.d.clean_wb) sim_profile[L1D_CLEAN_WB]++;
        if (cpu_l1_events.d.clean_busy) begin
            sim_profile[L1D_CLEAN_CYCLES]++;
            if (cpu_l1_events.d.stall) sim_profile[L1D_CLEAN_STALL]++;
        end
        if (cpu_l1_events.d.stall) sim_profile[L1D_STALL]++;
        if (cpu_l1_events.i.rd_hit) sim_profile[L1I_HIT]++;
        if (cpu_l1_events.i.rd_miss) sim_profile[L1I_MISS]++;
        if (cpu_l1_events.i.fill) sim_profile[L1I_FILLS]++;
        if (cpu_l1_events.i.fill_busy) sim_profile[L1I_FILL_CYCLES]++;
        if (cpu_l1_events.i.stall) sim_profile[L1I_STALL]++;
        sim_profile[int'(DBUS_OUT_0) + (profile_dbus_count > 3 ? 3 : profile_dbus_count)]++;
        if (ddr3_arb.pending) sim_profile[ddr3_arb.owner_display ? ARB_DISPLAY_BUSY : ARB_CPU_BUSY]++;
        if (ddr3_arb.cpu_req.Cyc && ddr3_arb.cpu_req.Stb) begin
            if (!ddr3_arb.cpu_rsp.Stall) sim_profile[ARB_CPU_REQ]++;
            else if (ddr3_arb.select_display || (ddr3_arb.pending && ddr3_arb.owner_display))
                sim_profile[ARB_CPU_BLOCK_DISPLAY]++;
            else sim_profile[ARB_CPU_BLOCK_DDR]++;
        end

        // Why the ROB head is not retiring.
        if (`EXU.retire_valid) sim_profile[H_RETIRE]++;
        else if (`EXU.rob_empty)
            sim_profile[profile_mispred_refill ? H_MISPREDICT
                        : profile_flush_refill ? H_FLUSH : H_FRONTEND]++;
        else if (`EXU.int_pending || `EXU.rob_done[`EXU.head]) sim_profile[H_OTHER]++;
        else case (profile_kind[int'(`EXU.head)])
            K_LSU:
                if (`EXU.exec_stage.serial_active && `EXU.exec_stage.serial_entry.tag == `EXU.head) begin
                    if (!`CDREQ.Cyc) sim_profile[H_MEM_LSU]++;
                    else if (riscv.cpu.riscv_ptw.select_ptw) sim_profile[H_MEM_WALK]++;
                    else sim_profile[H_MEM_BUS]++;
                end else begin
                    sim_profile[H_MEM_ISSUE]++;
                    sim_profile[profile_issue_cause()]++;
                end
            K_DIV: sim_profile[H_DIV]++;
            K_MUL: sim_profile[H_MUL]++;
            K_CTL: sim_profile[H_CTL]++;
            default: sim_profile[H_ALU]++;
        endcase
        if (!`EXU.mem_ready) begin
            if (`EXU.exec_stage.serial_active) sim_profile[MQ_BLOCK_SERIAL_BUS]++;
            else if (`EXU.exec_stage.serial_waiting) sim_profile[MQ_BLOCK_SERIAL_START]++;
            else sim_profile[MQ_FULL_WAIT_ROB]++;
        end

        // Retired branches by kind; mispredicts flush at retirement.
        if (riscv.cpu.retire) begin
            case (profile_branch[int'(`EXU.head)])
                BR_COND: sim_profile[`EXU.rob_br_mispred[`EXU.head] ? B_MISS_COND : B_COND]++;
                BR_JAL: sim_profile[`EXU.rob_br_mispred[`EXU.head] ? B_MISS_JAL : B_JAL]++;
                BR_INDIRECT: sim_profile[`EXU.rob_br_mispred[`EXU.head] ? B_MISS_INDIRECT : B_INDIRECT]++;
                BR_RETURN: sim_profile[`EXU.rob_br_mispred[`EXU.head] ? B_MISS_RETURN : B_RETURN]++;
                default: ;
            endcase
            if (`EXU.rob_br_mispred[`EXU.head]) sim_profile[B_MISPRED_FLUSH]++;
                if (profile_kind[int'(`EXU.head)] == K_LSU)
                    profile_latency(profile_store[int'(`EXU.head)] ? P_LIFE_STORE : P_LIFE_LOAD,
                                    profile_dispatched[int'(`EXU.head)]);
        end

            // Store buffer and memory queue.
            if (`XS.sb_accept) sim_profile[SB_ACCEPT]++;
            if (`XS.drain_done) sim_profile[SB_DRAINS]++;
            if (!`XS.drain_idle) sim_profile[SB_DRAIN_CYCLES]++;
            if (`XS.SB_ENABLED && int'(`XS.sb_count) == `XS.SB_DEPTH) sim_profile[SB_FULL_CYCLES]++;
            if (`XS.forward_start) sim_profile[MEM_FORWARD]++;
            sim_profile[int'(SB_OCC_0) + (int'(`XS.sb_count) > 4 ? 4 : int'(`XS.sb_count))]++;
            sim_profile[int'(MQ_OCC_0) + (int'(`XS.mem_count) > 4 ? 4 : int'(`XS.mem_count))]++;

            // L2 lookups by requesting L1 (port 0 is the L1I, port 1 the L1D).
            if (cache.l2.state == L1_LOOKUP && !cache.l2.walking) begin
                if (!cache.l2.req_port) sim_profile[cache.l2.hit ? L2_I_HIT : L2_I_MISS]++;
                else if (cache.l2.req.We) sim_profile[cache.l2.hit ? L2_D_WR_HIT : L2_D_WR_MISS]++;
                else sim_profile[cache.l2.hit ? L2_D_RD_HIT : L2_D_RD_MISS]++;
                if (!cache.l2.hit && cache.l2.lookup_victim_dirty && !(cache.l2.req.We && cache.l2.req.Tga))
                    sim_profile[L2_VICTIM_WB]++;
            end
            if (cache.l2.state == L1_FILL) sim_profile[L2_FILL_CYCLES]++;
            if (cache.l2.state == L1_WB) sim_profile[L2_WB_CYCLES]++;
        if (profile_mispred_refill && !`EXU.dispatch) sim_profile[B_REFILL_CYCLES]++;
        if (sim_marker != 0) sim_profile[MARKERS]++;

        // Requests dropped by a cycle abort (Cyc released with requests outstanding).
        if (profile_dbus_count != 0 && !`CDREQ.Cyc
            && !(`CDRSP.Ack || `CDRSP.Err || `CDRSP.Rty)) sim_profile[BUS_DATA_ABORT]++;
        if (profile_fbus_count != 0 && !`CIREQ.Cyc
            && !(`CIRSP.Ack || `CIRSP.Err || `CIRSP.Rty)) sim_profile[BUS_FETCH_ABORT]++;

        ready = 0;
        for (int i = 0; i < `EXU.IQ_DEPTH; i++)
            if (`EXU.issue_stage.iq_valid[i]
                && profile_available(int'(`EXU.issue_stage.iq[i].ps1))
                && profile_available(int'(`EXU.issue_stage.iq[i].ps2))) ready++;
        sim_profile[int'(P_READY_0) + (ready > 3 ? 3 : ready)]++;
        if (ready > `EXU.ALU_UNITS)
            sim_profile[P_IQ_BACKLOG] += 64'(ready - `EXU.ALU_UNITS);
    end

    // Tracking state runs even while counting is disabled.
    profile_now++;
    if (`EXU.dispatch) begin
        logic [2:0] kind, branch;
        kind = `EXU.is_branch || `EXU.alu_supported ? K_ALU
             : `EXU.ctl_supported ? K_CTL
             : `EXU.lsu_supported ? K_LSU
             : `EXU.idu.op.DIV || `EXU.idu.op.DIVU || `EXU.idu.op.REM || `EXU.idu.op.REMU ? K_DIV
             : K_MUL;
        branch = !`EXU.is_branch ? BR_NONE
               : `EXU.idu.op.JAL ? BR_JAL
               : !`EXU.idu.op.JALR ? BR_COND
               : `EXU.idu.rd == 0 && (`EXU.idu.rs1 == 1 || `EXU.idu.rs1 == 5) ? BR_RETURN
               : BR_INDIRECT;
        profile_kind[int'(`EXU.tail)] = kind;
        profile_branch[int'(`EXU.tail)] = branch;
        profile_dispatched[int'(`EXU.tail)] = profile_now;
        profile_store[int'(`EXU.tail)] = `EXU.idu.op.SB || `EXU.idu.op.SH || `EXU.idu.op.SW;
        profile_mispred_refill = 0;
        profile_flush_refill = 0;
    end
    if (`EXU.flush) begin
        profile_mispred_refill = riscv.cpu.retire && `EXU.rob_br_mispred[`EXU.head];
        profile_flush_refill = !profile_mispred_refill;
    end
    if (framebuffer_clean_start) begin
        logic [31:0] lo, hi;
        lo = 32'h1000_0000 + 32'({framebuffer_clean_first, 4'h0});
        hi = 32'h1000_0000 + 32'({framebuffer_clean_last, 4'hF});
        profile_fb_lo = profile_fb_valid && profile_fb_lo < lo ? profile_fb_lo : lo;
        profile_fb_hi = profile_fb_valid && profile_fb_hi > hi ? profile_fb_hi : hi;
        profile_fb_valid = 1;
    end
    // Core data and fetch ports: requests are timed from acceptance (Stb without
    // Stall) to their in-order Ack/Err/Rty; Cyc dropping abandons the rest.
    if (`CDREQ.Cyc && `CDREQ.Stb && !`CDRSP.Stall && profile_dbus_count < PROFILE_BUS_FIFO) begin
        int kind;
        kind = riscv.cpu.riscv_ptw.select_ptw ? 3
             : `EXU.exec_stage.serial_lsu.pending_amo || `EXU.exec_stage.serial_lsu.pending_lr
               || `EXU.exec_stage.serial_lsu.pending_sc ? 2
             : `CDREQ.We ? 1 : 0;
        profile_dbus_start[profile_dbus_count] = profile_now - 1;
        profile_dbus_block[profile_dbus_count] = kind * 4 + profile_region(`CDREQ.Adr);
        profile_dbus_count++;
    end
    if (`CDRSP.Ack || `CDRSP.Err || `CDRSP.Rty) begin
        if (profile_dbus_count != 0) begin
            if (sim_profile_enable && !rst)
                profile_latency(P_MEM + profile_dbus_block[0] * P_LAT_BLOCK, profile_dbus_start[0]);
            for (int i = 1; i < PROFILE_BUS_FIFO; i++) begin
                profile_dbus_block[i - 1] = profile_dbus_block[i];
                profile_dbus_start[i - 1] = profile_dbus_start[i];
            end
            profile_dbus_count--;
        end
    end else if (!`CDREQ.Cyc) profile_dbus_count = 0;
    if (`CIREQ.Cyc && `CIREQ.Stb && !`CIRSP.Stall && profile_fbus_count < PROFILE_BUS_FIFO) begin
        profile_fbus_start[profile_fbus_count] = profile_now - 1;
        profile_fbus_count++;
    end
    if (`CIRSP.Ack || `CIRSP.Err || `CIRSP.Rty) begin
        if (profile_fbus_count != 0) begin
            if (sim_profile_enable && !rst) profile_latency(P_FETCH, profile_fbus_start[0]);
            for (int i = 1; i < PROFILE_BUS_FIFO; i++)
                profile_fbus_start[i - 1] = profile_fbus_start[i];
            profile_fbus_count--;
        end
    end else if (!`CIREQ.Cyc) profile_fbus_count = 0;
    // L1D line requests to the L2 and L2 line requests to DDR3 (one outstanding each),
    // timed from the accepted request to its Ack.
    if (profile_l1d_busy && cpu_line_data_rsp.Ack) begin
        if (sim_profile_enable && !rst) profile_latency(P_L1D_LINE, profile_l1d_start);
        profile_l1d_busy = 0;
    end else if (!profile_l1d_busy && cpu_line_data_req.Cyc && cpu_line_data_req.Stb
                 && !cpu_line_data_rsp.Stall) begin
        profile_l1d_start = profile_now - 1;
        profile_l1d_busy = 1;
    end
    if (profile_ddr_busy && ddr3_arb.cpu_rsp.Ack) begin
        if (sim_profile_enable && !rst) profile_latency(P_DDR_LINE, profile_ddr_start);
        profile_ddr_busy = 0;
    end else if (!profile_ddr_busy && ddr3_arb.cpu_req.Cyc && ddr3_arb.cpu_req.Stb
                 && !ddr3_arb.cpu_rsp.Stall) begin
        profile_ddr_start = profile_now - 1;
        profile_ddr_busy = 1;
    end
    if (rst) begin
        profile_l1d_busy = 0;
        profile_ddr_busy = 0;
        profile_dbus_count = 0;
        profile_fbus_count = 0;
    end
end

`undef CIRSP
`undef CIREQ
`undef CDRSP
`undef CDREQ
`undef XS
`undef EXU
