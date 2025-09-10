// minimal RV32I implementation
`timescale 1ns/1ps

module simple_rv32i(
    input clk,
    input reset
);

// State Registers
reg [31:0] pc;
reg [31:0] reg_file [31:0];
reg [31:0] inst_mem [0:255];
reg [31:0] data_mem [0:255];

// --- IF Stage ---
wire [31:0] inst = inst_mem[pc >> 2];

// --- ID Stage ---
wire [4:0] opcode = inst[6:2];
wire [4:0] rd = inst[11:7];
wire [4:0] rs1 = inst[19:15];
wire [4:0] rs2 = inst[24:20];
wire [2:0] funct3 = inst[14:12];
wire [6:0] funct7 = inst[31:25];

// Immediate Generation
reg [31:0] imm;
always @(*) begin
    case(opcode)
        5'b00100, 5'b00000, 5'b11001: imm = {{21{inst[31]}},inst[30:20]}; // I-type
        5'b01000: imm = {{21{inst[31]}},inst[30:25],inst[11:7]}; // S-type
        5'b01101, 5'b00101: imm = {inst[31:12], 12'b0}; // U-type
        5'b11000: imm = {{20{inst[31]}},inst[7],inst[30:25],inst[11:8],1'b0}; // B-type
        5'b11011: imm = {{12{inst[31]}},inst[19:12],inst[20],inst[30:21],1'b0}; // J-type
        default: imm = 32'b0;
    endcase
end

// Control Logic (Combinatorial)
reg [3:0] inst_type;
reg [31:0] alu_result;
reg branched;
reg reg_write_en;
reg [31:0] reg_write_data;
reg mem_write_en;
reg [31:0] next_pc;

always @(*) begin
    // Default values
    inst_type = 4'bxxxx;
    alu_result = 32'b0;
    branched = 1'b0;
    reg_write_en = 1'b0;
    reg_write_data = 32'b0;
    mem_write_en = 1'b0;
    next_pc = pc + 4;

    case(opcode)
        5'b01100: inst_type = 4'b0000; // R-type
        5'b00100: inst_type = 4'b0001; // I-type ALU
        5'b00000: inst_type = 4'b0010; // I-type Load
        5'b01000: inst_type = 4'b0011; // S-type
        5'b01101: inst_type = 4'b0100; // LUI
        5'b00101: inst_type = 4'b0101; // AUIPC
        5'b11000: inst_type = 4'b0110; // B-type
        5'b11011: inst_type = 4'b0111; // JAL
        5'b11001: inst_type = 4'b1000; // JALR
        default: inst_type = 4'b1111; // Invalid
    endcase

    // ALU Logic
    begin
        reg [31:0] alu_op1 = reg_file[rs1];
        reg [31:0] alu_op2 = (inst_type == 4'b0001) ? imm : reg_file[rs2];
        case(funct3)
            3'b000: alu_result = (funct7 == 7'b0100000 && inst_type == 4'b0000) ? (alu_op1 - alu_op2) : (alu_op1 + alu_op2);
            3'b111: alu_result = alu_op1 & alu_op2;
            3'b110: alu_result = alu_op1 | alu_op2;
            3'b100: alu_result = alu_op1 ^ alu_op2;
            3'b010: alu_result = ($signed(alu_op1) < $signed(alu_op2)) ? 32'b1 : 32'b0;
            3'b011: alu_result = (alu_op1 < alu_op2) ? 32'b1 : 32'b0;
            3'b001: alu_result = alu_op1 << alu_op2[4:0];
            3'b101: alu_result = (funct7 == 7'b0100000) ? ($signed(alu_op1) >>> alu_op2[4:0]) : (alu_op1 >> alu_op2[4:0]);
            default: alu_result = 32'b0;
        endcase
    end

    // Branch Logic
    if (inst_type == 4'b0110) begin
        case(funct3)
            3'b000: branched = (reg_file[rs1] == reg_file[rs2]); // BEQ
            3'b001: branched = (reg_file[rs1] != reg_file[rs2]); // BNE
            3'b100: branched = ($signed(reg_file[rs1]) < $signed(reg_file[rs2])); // BLT
            3'b101: branched = ($signed(reg_file[rs1]) >= $signed(reg_file[rs2])); // BGE
        endcase
    end

    // Master Control and Write-Back Mux
    case (inst_type)
        4'b0000, 4'b0001: begin // R-type, I-type ALU
            reg_write_en = 1'b1;
            reg_write_data = alu_result;
        end
        4'b0010: begin // Load
            reg_write_en = 1'b1;
            reg_write_data = data_mem[(reg_file[rs1] + imm) >> 2];
        end
        4'b0011: begin // Store
            mem_write_en = 1'b1;
        end
        4'b0100: begin // LUI
            reg_write_en = 1'b1;
            reg_write_data = imm;
        end
        4'b0101: begin // AUIPC
            reg_write_en = 1'b1;
            reg_write_data = pc + imm;
        end
        4'b0111, 4'b1000: begin // JAL, JALR
            reg_write_en = 1'b1;
            reg_write_data = pc + 4;
        end
    endcase
    
    // Next PC Logic
    if ((inst_type == 4'b0110 && branched) || inst_type == 4'b0111) begin // Branch or JAL
        next_pc = pc + imm;
    end else if (inst_type == 4'b1000) begin // JALR
        next_pc = (reg_file[rs1] + imm) & ~1;
    end else begin
        next_pc = pc + 4;
    end
end


// --- SEQUENTIAL STATE UPDATE ---
always @(posedge clk or posedge reset) begin
    if (reset) begin
        pc <= 0;
        // ? Proper reset for reg_file is important in real hardware
        // ? for (integer i = 0; i < 32; i = i + 1) reg_file[i] <= 0;
    end else begin
        // Update PC
        pc <= next_pc;

        // Register File Write
        if (reg_write_en && rd != 0) begin
            reg_file[rd] <= reg_write_data;
        end

        // Data Memory Write
        if (mem_write_en) begin
            // TODO: Add full funct3 support for SB, SH here
            data_mem[(reg_file[rs1] + imm) >> 2] <= reg_file[rs2];
        end
    end
end

endmodule
