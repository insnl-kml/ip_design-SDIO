// -----------------------------------------------------------------------------
// iobuf_model.v
// Model perilaku sederhana untuk primitive Xilinx IOBUF.
// HANYA untuk simulator non-Xilinx (misalnya Verilator).
// Di Vivado (xsim), JANGAN sertakan file ini: Vivado sudah punya IOBUF asli
// di library UNISIM.
//
//   T = 1 -> pin dilepas (high-Z), host mendengar
//   T = 0 -> pin dikendalikan dengan nilai I
//   O     -> nilai yang terbaca di pin
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module IOBUF (
    output wire O,
    inout  wire IO,
    input  wire I,
    input  wire T
);
    assign IO = T ? 1'bz : I;
    assign O  = IO;
endmodule
