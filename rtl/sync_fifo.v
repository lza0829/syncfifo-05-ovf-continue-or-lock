// Top-level synchronous queue: storage + pointers + occupancy lamps.
// Overflow discipline pin (ovf_lock_en) selects what a write past full does:
//   0 丢弃续服: extra bytes are dropped, ovf stays a plain observable alarm,
//               and legal pops are never blocked by the overflow state.
//   1 溢钉锁队: the first write past full pins the formation; later writes are
//               void and pops are blocked until ovf_clear, level frozen at DEPTH.
// Writes below full are never reordered by either discipline.
`include "fifo_params.vh"

module sync_fifo #(
    parameter integer DATA_W   = `FIFO_DATA_W,
    parameter integer DEPTH    = `FIFO_DEPTH,
    parameter integer ADDR_W   = `FIFO_ADDR_W,
    parameter integer AF_LEVEL = `FIFO_AF_LEVEL,
    parameter integer AE_LEVEL = `FIFO_AE_LEVEL
) (
    input  wire                 clk,
    input  wire                 rst_n,
    input  wire                 wr_en,
    input  wire [DATA_W-1:0]    wr_data,
    input  wire                 rd_en,
    input  wire                 ovf_lock_en,
    input  wire                 ovf_clear,
    output wire [DATA_W-1:0]    rd_data,
    output wire                 full,
    output wire                 empty,
    output wire                 almost_full,
    output wire                 almost_empty,
    output wire                 ovf,
    output wire [ADDR_W:0]      level
);
    wire [ADDR_W-1:0] wptr;
    wire [ADDR_W-1:0] rptr;
    wire              we;
    wire              ptr_full;
    wire              ptr_empty;

    // Sticky overflow alarm: set by a write attempted while full, held until
    // ovf_clear (or reset). Purely observable in 续服 mode; gates pops in 锁队 mode.
    reg ovf_sticky;
    wire ovf_set = wr_en & ptr_full;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            ovf_sticky <= 1'b0;
        else if (ovf_clear)
            ovf_sticky <= 1'b0;
        else if (ovf_set)
            ovf_sticky <= 1'b1;
    end

    assign ovf = ovf_sticky;

    // 锁队档：溢出未清除前弹出被挡住、写入一律无效，队形钉在满载那一拍。
    wire locked  = ovf_lock_en & ovf_sticky;
    wire pop_ok  = rd_en & ~locked;
    wire push_ok = wr_en & ~locked;

    assign we = push_ok & ~ptr_full;

    fifo_ptr #(
        .DEPTH(DEPTH),
        .ADDR_W(ADDR_W)
    ) u_ptr (
        .clk   (clk),
        .rst_n (rst_n),
        .push  (push_ok),
        .pop   (pop_ok),
        .wptr  (wptr),
        .rptr  (rptr),
        .count (level),
        .full  (ptr_full),
        .empty (ptr_empty)
    );

    fifo_mem #(
        .DATA_W(DATA_W),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) u_mem (
        .clk   (clk),
        .we    (we),
        .waddr (wptr),
        .wdata (wr_data),
        .raddr (rptr),
        .rdata (rd_data)
    );

    fifo_flags #(
        .ADDR_W  (ADDR_W),
        .DEPTH   (DEPTH),
        .AF_LEVEL(AF_LEVEL),
        .AE_LEVEL(AE_LEVEL)
    ) u_flags (
        .level        (level),
        .full         (full),
        .empty        (empty),
        .almost_full  (almost_full),
        .almost_empty (almost_empty)
    );
endmodule
