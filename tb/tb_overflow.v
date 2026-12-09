`timescale 1ns/1ps
`include "../rtl/fifo_params.vh"

// 满后连写夹具：同一串激励先后打两档溢出纪律（翻面重打）。
//   档0 丢弃续服：多写的字节不进队，ovf 仅作可观测告警，合法弹出不被锁死。
//   档1 溢钉锁队：第一次满后再写即钉死队形，后续写入一律无效，
//                 溢出未清除前弹出也被挡住，对拍长度冻结在深度。
// 甲乙两队各自独立：甲这次溢出态不得锁死或串改乙队列，翻面同理。
module tb_overflow;
    localparam integer DATA_W    = `FIFO_DATA_W;
    localparam integer DEPTH     = `FIFO_DEPTH;
    localparam integer ADDR_W    = `FIFO_ADDR_W;
    localparam integer BURST     = 4;   // 满后连写拍数
    localparam integer EDGE_POPS = 3;   // 溢出沿后试弹拍数
    localparam integer BOTH_CYC  = 2;   // 锁死窗口内同拍读写拍数

    reg               clk;
    reg               rst_n;
    reg               mode_jia;   // 甲队纪律：0=丢弃续服 1=溢钉锁队
    reg               mode_yi;    // 乙队纪律
    reg               wr_en;
    reg  [DATA_W-1:0] wr_data;
    reg               rd_en;
    reg               clr;

    wire [DATA_W-1:0] rd_data_j;
    wire [DATA_W-1:0] rd_data_y;
    wire              full_j;
    wire              full_y;
    wire              empty_j;
    wire              empty_y;
    wire              af_j;
    wire              af_y;
    wire              ae_j;
    wire              ae_y;
    wire              ovf_j;
    wire              ovf_y;
    wire [ADDR_W:0]   lvl_j;
    wire [ADDR_W:0]   lvl_y;

    integer errors;
    integer i;
    integer guard;
    reg [DATA_W-1:0] d;
    reg [DATA_W-1:0] saw_j;
    reg [DATA_W-1:0] saw_y;
    reg [DATA_W-1:0] exp_j [0:255];
    reg [DATA_W-1:0] exp_y [0:255];
    integer hj;
    integer tj;
    integer hy;
    integer ty;
    integer served_j;
    integer served_y;
    integer froz_j;
    integer froz_y;
    integer lvl_bj;
    integer lvl_by;
    integer indep_ok;

    sync_fifo #(
        .DATA_W(DATA_W),
        .DEPTH(DEPTH),
        .ADDR_W(ADDR_W),
        .AF_LEVEL(`FIFO_AF_LEVEL),
        .AE_LEVEL(`FIFO_AE_LEVEL)
    ) dut_jia (
        .clk(clk),
        .rst_n(rst_n),
        .wr_en(wr_en),
        .wr_data(wr_data),
        .rd_en(rd_en),
        .ovf_lock_en(mode_jia),
        .ovf_clear(clr),
        .rd_data(rd_data_j),
        .full(full_j),
        .empty(empty_j),
        .almost_full(af_j),
        .almost_empty(ae_j),
        .ovf(ovf_j),
        .level(lvl_j)
    );

    sync_fifo #(
        .DATA_W(DATA_W),
        .DEPTH(DEPTH),
        .ADDR_W(ADDR_W),
        .AF_LEVEL(`FIFO_AF_LEVEL),
        .AE_LEVEL(`FIFO_AE_LEVEL)
    ) dut_yi (
        .clk(clk),
        .rst_n(rst_n),
        .wr_en(wr_en),
        .wr_data(wr_data),
        .rd_en(rd_en),
        .ovf_lock_en(mode_yi),
        .ovf_clear(clr),
        .rd_data(rd_data_y),
        .full(full_y),
        .empty(empty_y),
        .almost_full(af_y),
        .almost_empty(ae_y),
        .ovf(ovf_y),
        .level(lvl_y)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 同一串满后连写夹具：灌满 -> 满后连写 -> 溢出沿后试弹 ->
    // 锁死窗口内同拍读写 -> 清告警 -> 多拍弹出到双空。
    task run_fixture;
        input [31:0] phase;
        begin
            // 复位清空（含溢出告警）
            wr_en = 0;
            rd_en = 0;
            clr = 0;
            wr_data = 0;
            rst_n = 0;
            repeat (3) @(posedge clk);
            #1;
            rst_n = 1;
            @(posedge clk);
            #1;
            hj = 0;
            tj = 0;
            hy = 0;
            ty = 0;
            if (ovf_j !== 1'b0 || ovf_y !== 1'b0) begin
                $display("FAIL phase=%0d reset did not clear ovf", phase);
                errors = errors + 1;
            end

            // 灌满：未满写入顺序即期望弹出顺序，本题不准动
            for (i = 0; i < DEPTH; i = i + 1) begin
                d = i[DATA_W-1:0] ^ 8'hA5;
                exp_j[tj] = d;
                tj = tj + 1;
                exp_y[ty] = d;
                ty = ty + 1;
                wr_data = d;
                wr_en = 1;
                @(posedge clk);
                #1;
                wr_en = 0;
            end
            if (!full_j || !full_y || lvl_j != DEPTH || lvl_y != DEPTH) begin
                $display("FAIL phase=%0d fill did not top out lvl=%0d/%0d", phase, lvl_j, lvl_y);
                errors = errors + 1;
            end

            // 满后连写：多写的字节两档都不许进队，告警都必须可观测
            for (i = 0; i < BURST; i = i + 1) begin
                wr_data = 8'hE0 + i[DATA_W-1:0];
                wr_en = 1;
                @(posedge clk);
                #1;
                wr_en = 0;
                if (lvl_j != DEPTH || lvl_y != DEPTH) begin
                    $display("FAIL phase=%0d burst moved level j=%0d y=%0d", phase, lvl_j, lvl_y);
                    errors = errors + 1;
                end
            end
            if (ovf_j !== 1'b1 || ovf_y !== 1'b1) begin
                $display("FAIL phase=%0d overflow alarm not observable", phase);
                errors = errors + 1;
            end

            // 溢出沿后试弹：续服档照弹，锁队档被挡住且对拍长度冻结在深度
            served_j = 0;
            served_y = 0;
            froz_j = 1;
            froz_y = 1;
            for (i = 0; i < EDGE_POPS; i = i + 1) begin
                lvl_bj = lvl_j;
                lvl_by = lvl_y;
                saw_j = rd_data_j;
                saw_y = rd_data_y;
                rd_en = 1;
                @(posedge clk);
                #1;
                rd_en = 0;
                if (lvl_j == lvl_bj - 1) begin
                    if (saw_j !== exp_j[hj]) begin
                        $display("FAIL phase=%0d jia pop order got=%h exp=%h", phase, saw_j, exp_j[hj]);
                        errors = errors + 1;
                    end
                    hj = hj + 1;
                    served_j = served_j + 1;
                end
                if (lvl_y == lvl_by - 1) begin
                    if (saw_y !== exp_y[hy]) begin
                        $display("FAIL phase=%0d yi pop order got=%h exp=%h", phase, saw_y, exp_y[hy]);
                        errors = errors + 1;
                    end
                    hy = hy + 1;
                    served_y = served_y + 1;
                end
                if (lvl_j != DEPTH) froz_j = 0;
                if (lvl_y != DEPTH) froz_y = 0;
            end

            // 两档轴向必须与各自所选纪律一致
            if (mode_jia) begin
                if (served_j != 0 || !froz_j) begin
                    $display("FAIL phase=%0d jia lock discipline served=%0d froz=%0d", phase, served_j, froz_j);
                    errors = errors + 1;
                end
            end else begin
                if (served_j != EDGE_POPS || froz_j) begin
                    $display("FAIL phase=%0d jia continue discipline served=%0d froz=%0d", phase, served_j, froz_j);
                    errors = errors + 1;
                end
            end
            if (mode_yi) begin
                if (served_y != 0 || !froz_y) begin
                    $display("FAIL phase=%0d yi lock discipline served=%0d froz=%0d", phase, served_y, froz_y);
                    errors = errors + 1;
                end
            end else begin
                if (served_y != EDGE_POPS || froz_y) begin
                    $display("FAIL phase=%0d yi continue discipline served=%0d froz=%0d", phase, served_y, froz_y);
                    errors = errors + 1;
                end
            end

            // 甲乙独立：被锁一队的溢出态不得拖住另一队的合法弹出
            indep_ok = 1;
            if (mode_jia != mode_yi) begin
                if (mode_jia && served_y != EDGE_POPS) indep_ok = 0;
                if (mode_yi && served_j != EDGE_POPS) indep_ok = 0;
            end

            // 锁死窗口内同拍读写：续服的一队照常收发，被锁的一队钉死
            for (i = 0; i < BOTH_CYC; i = i + 1) begin
                d = 8'h5C + i[DATA_W-1:0];
                lvl_bj = lvl_j;
                lvl_by = lvl_y;
                saw_j = rd_data_j;
                saw_y = rd_data_y;
                wr_data = d;
                wr_en = 1;
                rd_en = 1;
                @(posedge clk);
                #1;
                wr_en = 0;
                rd_en = 0;
                if (!mode_jia) begin
                    if (lvl_j != lvl_bj) begin
                        $display("FAIL phase=%0d jia both-cycle level drift %0d->%0d", phase, lvl_bj, lvl_j);
                        errors = errors + 1;
                    end
                    if (saw_j !== exp_j[hj]) begin
                        $display("FAIL phase=%0d jia both-cycle got=%h exp=%h", phase, saw_j, exp_j[hj]);
                        errors = errors + 1;
                    end
                    hj = hj + 1;
                    exp_j[tj] = d;
                    tj = tj + 1;
                end else begin
                    if (lvl_j != DEPTH) begin
                        $display("FAIL phase=%0d jia lock moved in window lvl=%0d", phase, lvl_j);
                        errors = errors + 1;
                    end
                end
                if (!mode_yi) begin
                    if (lvl_y != lvl_by) begin
                        $display("FAIL phase=%0d yi both-cycle level drift %0d->%0d", phase, lvl_by, lvl_y);
                        errors = errors + 1;
                    end
                    if (saw_y !== exp_y[hy]) begin
                        $display("FAIL phase=%0d yi both-cycle got=%h exp=%h", phase, saw_y, exp_y[hy]);
                        errors = errors + 1;
                    end
                    hy = hy + 1;
                    exp_y[ty] = d;
                    ty = ty + 1;
                end else begin
                    if (lvl_y != DEPTH) begin
                        $display("FAIL phase=%0d yi lock moved in window lvl=%0d", phase, lvl_y);
                        errors = errors + 1;
                    end
                end
            end
            if (!indep_ok) begin
                $display("FAIL phase=%0d mate queue dragged by overflow lock", phase);
                errors = errors + 1;
            end

            // 告警在清除前必须一直可观测
            if (ovf_j !== 1'b1 || ovf_y !== 1'b1) begin
                $display("FAIL phase=%0d alarm lost before clear", phase);
                errors = errors + 1;
            end

            // 清除溢出告警：锁队档解锁，续服档告警熄灭
            clr = 1;
            @(posedge clk);
            #1;
            clr = 0;
            if (ovf_j !== 1'b0 || ovf_y !== 1'b0) begin
                $display("FAIL phase=%0d ovf_clear did not clear", phase);
                errors = errors + 1;
            end

            // 多拍弹出直到双空：顺序仍是灌入顺序，连写字节不得混入
            guard = 0;
            while (((tj > hj) || (ty > hy)) && (guard < 4 * DEPTH + 16)) begin
                saw_j = rd_data_j;
                saw_y = rd_data_y;
                rd_en = 1;
                @(posedge clk);
                #1;
                rd_en = 0;
                if (tj > hj) begin
                    if (saw_j !== exp_j[hj]) begin
                        $display("FAIL phase=%0d jia drain got=%h exp=%h", phase, saw_j, exp_j[hj]);
                        errors = errors + 1;
                    end
                    hj = hj + 1;
                end
                if (ty > hy) begin
                    if (saw_y !== exp_y[hy]) begin
                        $display("FAIL phase=%0d yi drain got=%h exp=%h", phase, saw_y, exp_y[hy]);
                        errors = errors + 1;
                    end
                    hy = hy + 1;
                end
                guard = guard + 1;
            end
            if ((tj != hj) || (ty != hy)) begin
                $display("FAIL phase=%0d drain stuck j=%0d/%0d y=%0d/%0d", phase, hj, tj, hy, ty);
                errors = errors + 1;
            end
            if (!empty_j || !empty_y || lvl_j != 0 || lvl_y != 0) begin
                $display("FAIL phase=%0d not empty after drain lvl=%0d/%0d", phase, lvl_j, lvl_y);
                errors = errors + 1;
            end

            $display("OVF_AXIS phase=%0d inst=jia lock=%0d pop_continue=%0d level_frozen=%0d",
                     phase, mode_jia, (served_j > 0) ? 1 : 0, froz_j);
            $display("OVF_AXIS phase=%0d inst=yi lock=%0d pop_continue=%0d level_frozen=%0d",
                     phase, mode_yi, (served_y > 0) ? 1 : 0, froz_y);
            $display("OVF_INDEP phase=%0d ok=%0d", phase, indep_ok);
        end
    endtask

    initial begin
        errors = 0;
        mode_jia = 0;
        mode_yi = 0;

        // 第一遍：甲溢钉锁队、乙丢弃续服
        mode_jia = 1;
        mode_yi = 0;
        run_fixture(1);

        // 翻面：同一串满后连写重打，锁队与否与能否续弹一起对调
        mode_jia = 0;
        mode_yi = 1;
        run_fixture(2);

        if (errors == 0)
            $display("OVERFLOW_PASS phases=2");
        else
            $display("OVERFLOW_FAIL errors=%0d", errors);
        $finish;
    end
endmodule
