// Made by ucode/uasm.py from ucode/k7.uc. Do not edit.
//
// The microcode ROM: 280 of 1024 words of 354 bits. Addresses without a word raise #UD.
module k7_urom
    import k7_pkg::*;
(
    input  logic       clk,
    input  logic [9:0] a,
    output uword_t     q
);
    always_ff @(posedge clk)
        unique case (a)
            // aaa.w/ozc AX, AX ; end
            10'd0: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b56000fff0002e00fc060000;
            // movzx.d T0, AH | movzx.d T1, AX
            10'd1: q <= 354'h8080000000000000ffffff0000000fc00000096827f03f0000000fc08000096823f9bf0000000fc080000;
            // movzx.d T0, AX
            10'd2: q <= 354'h8000000000000000ffffff0000000fc000000000ffffff0000000fc00000096823f03f0000000fc080000;
            // aas.w/ozc AX, AX ; end
            10'd3: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b66000fff0002e00fc060000;
            // daa.b/ozc AX, AX ; end
            10'd4: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b34000fff0003e00fc040000;
            // das.b/ozc AX, AX ; end
            10'd5: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b44000fff0003e00fc040000;
            // push.v #NEXT | jmp.v #IMM ; end
            10'd8: q <= 354'h1400000000000000000ffffff0000000fc000000a12ffffff0800000fc020000902ffffff3000010fc020000;
            // mov.d T0, #IMM | mov.d T1, #IMM2
            10'd9: q <= 354'h9380000000000000ffffff0000000fc00000090827ffff2800000fc08000090823ffff0800000fc080000;
            // and.d EF, EF, #K | mov.d DF, #1 ; end k=0xfffffbff
            10'd10: q <= 354'h14000000fffffbff000ffffff0000000fc0000009085fffff4800000fc080010848596fff4000000fc080000;
            // and.d EF, EF, #K ; end k=0xfffffdff
            10'd11: q <= 354'h14000000fffffdff000ffffff0000000fc000000000ffffff0000000fc000000848596fff4000000fc080000;
            // or.d EF, EF, #K | mov.d DF, #-1 ; end k=0x400
            10'd12: q <= 354'h1400000000000400000ffffff0000000fc0000009085fffff4800000fc080ff0818596fff4000000fc080000;
            // or.d EF, EF, #K ; end k=0x200
            10'd13: q <= 354'h1400000000000200000ffffff0000000fc000000000ffffff0000000fc000000818596fff4000000fc080000;
            // load.o T0, [DSO:SI]a | cmp.o/ozc T0, [ES:DI]a | step.a SI, SI, DF, #LOG
            10'd14: q <= 354'h9b40000000000b9a1865ff6000000fc0a0000870fc8fc70200f40fc50000090823ffc60200147fc500000;
            // mov.o AX, [DSO:SI]a | step.a SI, SI, DF, #LOG ; end
            10'd15: q <= 354'h1400000000000000000ffffff0000000fc000000b9a1865ff6000000fc0a0000900000fc60200147fc500000;
            // load.o T0, [DSO:SI]a | store.o [ES:DI]a, T0 | step.a SI, SI, DF, #LOG
            10'd16: q <= 354'h9c00000000000b9a1865ff6000000fc0a0000900fff2070000120fc50000090823ffc60200147fc500000;
            // cmp.o/ozc AX, [ES:DI]a | step.a DI, DI, DF, #LOG ; end
            10'd17: q <= 354'h1400000000000000000ffffff0000000fc000000b9a1c75ff6000000fc0a0000870fc0fc70200f40fc500000;
            // store.o [ES:DI]a, AX | step.a DI, DI, DF, #LOG ; end
            10'd18: q <= 354'h1400000000000000000ffffff0000000fc000000b9a1c75ff6000000fc0a0000900fff0070000120fc500000;
            // and.d T1, DX, #K | load.o T2, [ES:DI]a ; k=0xffff
            10'd19: q <= 354'h9ec000000ffff000ffffff0000000fc0000009082bffc70200140fc500000848242fff4000000fc080000;
            // and.d T1, DX, #K | load.o T0, [DSO:SI]a ; k=0xffff
            10'd20: q <= 354'ha00000000ffff000ffffff0000000fc00000090823ffc60200147fc500000848242fff4000000fc080000;
            // mov.d T7, #LVL | ctr.d T7 ; count ENTER0
            10'd21: q <= 354'hc08fa4400000000000ffffff0000000fc000000c28fcffff0000000fc0800009083fffff2000000fc080000;
            // load.v T0, [SS:BP]s | mov.s SP, BP | add.s SP, SP, #PS
            10'd22: q <= 354'h8f4000000000080c104fff5000000fc0c000090c10417f0000000fc0c000090823ffc50200142fc620000;
            // imul.v _, RM, #IMM, REG | mulr/ozc REG ; end
            10'd23: q <= 354'h1400000000000000000ffffff0000000fc000000a8283ffff0000e00fc020000a72fe1fe00800000fc020000;
            // mov.o AX, [IO:_+IMB]d ; end
            10'd24: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000900000fff02001c6fc403000;
            // and.d T1, DX, #K | mov.o AX, [IO:T1]d ; end k=0xffff
            10'd25: q <= 354'h140000000000ffff000ffffff0000000fc000000900000fc902001c6fc400000848242fff4000000fc080000;
            // store.o [IO:_+IMB]d, AX ; end
            10'd26: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000900fff03f00001a6fc403000;
            // and.d T1, DX, #K | store.o [IO:T1]d, AX ; end k=0xffff
            10'd27: q <= 354'h140000000000ffff000ffffff0000000fc000000900fff00900001a6fc400000848242fff4000000fc080000;
            // jcx.v?opc CX, #IMM ; end
            10'd28: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c52fc1fff0812000fc020000;
            // dec.a CX, CX | jcx.v?opc CX, #IMM ; end
            10'd29: q <= 354'h1400000000000000000ffffff0000000fc000000c52fc1fff0812000fc02000092a041fff0000000fc0a0000;
            // dec.a CX, CX | jcx.v?opc CX, #IMM ; end
            10'd30: q <= 354'h1400000000000000000ffffff0000000fc000000c52fc1fff0812000fc02000092a041fff0000000fc0a0000;
            // dec.a CX, CX | jcx.v?opc CX, #IMM ; end
            10'd31: q <= 354'h1400000000000000000ffffff0000000fc000000c52fc1fff0812000fc02000092a041fff0000000fc0a0000;
            // mov.d T0, #IMM | mov.d T1, #IMM2
            10'd32: q <= 354'h92c0000000000000ffffff0000000fc00000090827ffff2800000fc08000090823ffff0800000fc080000;
            // rdf.b AH, #2 ; end
            10'd33: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000ba49a6fff4807000fc040020;
            // wrf.b/zc AH ; end
            10'd34: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000bb4fff9bf0000600fc040000;
            // mov.v RM, SEGR ; end
            10'd37: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc0000009028618ff0000000fc020000;
            // and.d T1, RM, #K ; k=0xffff
            10'd38: q <= 354'h918000000ffff000ffffff0000000fc000000000ffffff0000000fc000000848261fff4000000fc080000;
            // load.v T0, [SS:SP]s | add.s SP, SP, #PS | mov.v OPR, T0 ; end
            10'd39: q <= 354'h14000000000000009028a223f0000000fc02000080c104fff5000000fc0c000090823ffc40200142fc620000;
            // load.v T0, [SS:SP]s | add.s SP, SP, #PS | mov.v RM, T0 ; end
            10'd40: q <= 354'h140000000000000090286123f0000000fc02000080c104fff5000000fc0c000090823ffc40200142fc620000;
            // load.v T1, [SS:SP]s
            10'd41: q <= 354'h91c0000000000000ffffff0000000fc000000000ffffff0000000fc00000090827ffc40200142fc620000;
            // ; if d32 POPAD
            10'd42: q <= 354'h408d63a00000000000ffffff0000000fc000000000ffffff0000000fc000000000ffffff0000000fc000000;
            // load.v T6, [SS:SP]s
            10'd43: q <= 354'h8a40000000000000ffffff0000000fc000000000ffffff0000000fc0000009083bffc40200142fc620000;
            // push.v SEGO ; end
            10'd44: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000902fff93f0000010fc020000;
            // ; if d32 PUSHAD
            10'd45: q <= 354'h408be3200000000000ffffff0000000fc000000000ffffff0000000fc000000000ffffff0000000fc000000;
            // rdf.d T0, EF
            10'd46: q <= 354'h8a00000000000000ffffff0000000fc000000000ffffff0000000fc000000ba823f5bf0007000fc080000;
            // load.v T0, [SS:SP]s | add.s SP, SP, #PS | jmpr.v T0 ; end
            10'd47: q <= 354'h1400000000000000a22fff23f0000000fc02000080c104fff5000000fc0c000090823ffc40200142fc620000;
            // load.v T0, [SS:SP]s | add.s T1, SP, #PS
            10'd48: q <= 354'h9140000000000000ffffff0000000fc00000080c244fff5000000fc0c000090823ffc40200142fc620000;
            // load.v T0, [SS:SP]s | load.v T1, [SS:SP+PS]s | mov.d T4, SP
            10'd49: q <= 354'h948000000000090833f13f0000000fc08000090827ffc40200142fc62a00090823ffc40200142fc620000;
            // load.v T0, [SS:SP]s | load.v T1, [SS:SP+PS]s | add.s T4, SP, #IMZ ; goto FARR
            10'd50: q <= 354'h948000000000080c304fff1000000fc0c000090827ffc40200142fc62a00090823ffc40200142fc620000;
            // mov.o T0, RM | mov.o RM, REG | mov.o REG, T0 ; end
            10'd51: q <= 354'h140000000000000090082023f0000000fc00000090086183f0000000fc00000090020887f0000000fc000000;
            // mov.v T0, OPR | mov.v OPR, AX | mov.v AX, T0 ; end
            10'd52: q <= 354'h140000000000000090200023f0000000fc0200009028a203f0000000fc0200009022088bf0000000fc020000;
            // movzx.d T0, AX | mov.b AX, [DSO:BX+T0*1]a ; end
            10'd53: q <= 354'h1400000000000000000ffffff0000000fc000000904000fc302001472054000096823f03f0000000fc080000;
            // mov.d T5, #3 | mov.d T6, #NEXT ; goto DELIVER
            10'd55: q <= 354'h9800000000000000ffffff0000000fc0000009083bffff3000000fc08000090837ffff4800000fc080030;
            // mov.d T5, #IMB | mov.d T6, #NEXT ; goto DELIVER
            10'd56: q <= 354'h9800000000000000ffffff0000000fc0000009083bffff3000000fc08000090837ffff1800000fc080000;
            // tstf?0 ; test INTO4
            10'd57: q <= 354'h8097a5f00000000000ffffff0000000fc000000000ffffff0000000fc000000c12ffffff0004000fc020000;
            // load.v T0, [SS:SP]s | load.v T1, [SS:SP+PS]s | add.s T5, SP, #PS
            10'd58: q <= 354'h958000000000080c344fff5000000fc0c000090827ffc40200142fc62a00090823ffc40200142fc620000;
            // mov.d T5, #1 | mov.d T6, #NEXT ; goto DELIVER
            10'd59: q <= 354'h9800000000000000ffffff0000000fc0000009083bffff3000000fc08000090837ffff4800000fc080010;
            // bsf.v/z REG, REG, RM ; end
            10'd60: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000af282087f0002400fc020000;
            // bsr.v/z REG, REG, RM ; end
            10'd61: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b0282087f0002400fc020000;
            // bts.v/c RM, RM, REG ; end
            10'd63: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000ab286183f0000200fc020000;
            // btr.v/c RM, RM, REG ; end
            10'd64: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000ac286183f0000200fc020000;
            // btc.v/c RM, RM, REG ; end
            10'd65: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000ad286183f0000200fc020000;
            // rsr T0, #CR0
            10'd66: q <= 354'ha100000000000000ffffff0000000fc000000000ffffff0000000fc000000bd823ffff4800000fc020180;
            // mov.o T0, RM | cmp.o/ozc AX, RM | cmov.o?4 RM, RM, REG
            10'd67: q <= 354'h88000000000009b086183f0082000fc000000870fc087f0000e00fc00000090020887f0000000fc000000;
            // imul.v _, REG, RM, REG | mulr/ozc REG ; end
            10'd70: q <= 354'h1400000000000000000ffffff0000000fc000000a8283ffff0000e00fc020000a72fe08600000000fc020000;
            // rsr RM, #CRN ; end
            10'd75: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000bd887ffff8800000fc020000;
            // rsr RM, #DRN ; end
            10'd76: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000bd887ffff9000000fc020000;
            // wsr RM, #CRN ; drain after
            10'd77: q <= 354'h1800a0c0000000000000ffffff0000000fc000000000ffffff0000000fc000000be8fff87f8800000fc020000;
            // wsr RM, #DRN ; drain after end
            10'd78: q <= 354'h19400000000000000000ffffff0000000fc000000000ffffff0000000fc000000be8fff87f9000000fc020000;
            // shld.v/ozc RM, RM, REG, CX, #IMM ; end
            10'd83: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b128618010807e00fc020000;
            // shrd.v/ozc RM, RM, REG, CX, #IMM ; end
            10'd84: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b228618010807e00fc020000;
            // mov.o T0, RM | add.o/ozc T1, RM, REG | mov.o REG, T0
            10'd89: q <= 354'h878000000000090082023f0000000fc00000080026183f0000e00fc00000090020887f0000000fc000000;
            // rsr T0, #CR0
            10'd108: q <= 354'ha180000000000000ffffff0000000fc000000000ffffff0000000fc000000bd823ffff4800000fc020180;
            // mov.d T1, RM
            10'd109: q <= 354'ha200000000000000ffffff0000000fc000000000ffffff0000000fc00000090827f87f0000000fc080000;
            // bts.v/c RM, RM, #IMM ; end
            10'd111: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000ab2861fff0800200fc020000;
            // btr.v/c RM, RM, #IMM ; end
            10'd112: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000ac2861fff0800200fc020000;
            // btc.v/c RM, RM, #IMM ; end
            10'd113: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000ad2861fff0800200fc020000;
            // mov.v T0, RM | push.v #NEXT | jmpr.v T0 ; end
            10'd114: q <= 354'h1400000000000000a22fff23f0000000fc020000902ffffff3000010fc02000090220887f0000000fc020000;
            // push.v RM ; end
            10'd117: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000902fff87f0000010fc020000;
            // mul.o AX, AX, RM, DX | mulr?1/ozc DX ; end
            10'd118: q <= 354'h1400000000000000000ffffff0000000fc000000a820bffff0020e00fc020000a600008420000000fc000000;
            // imul.o AX, AX, RM, DX | mulr?1/ozc DX ; end
            10'd119: q <= 354'h1400000000000000000ffffff0000000fc000000a820bffff0020e00fc020000a700008420000000fc000000;
            // div.o T0, AX, RM, DX | mulr T1 ; if byte DIVB
            10'd120: q <= 354'h608220900000000000ffffff0000000fc000000a8227ffff0000000fc020000a902008420000000fc000000;
            // idiv.o T0, AX, RM, DX | mulr T1 ; if byte DIVB
            10'd121: q <= 354'h608320900000000000ffffff0000000fc000000a8227ffff0000000fc020000aa02008420000000fc000000;
            // lea T2, [OP] | load.v T0, [OP] | load.v T1, [DSO:T2+PS]d
            10'd263: q <= 354'h8b8000000000090827ffca0200147fc42a00090823ffff02000c0fc020000a322bffff0000080fc020000;
            // ctr.a CX ; count NONE
            10'd270: q <= 354'hc09ba6900000000000ffffff0000000fc000000000ffffff0000000fc000000c2afc1fff0000000fc0a0000;
            // ctr.a CX ; count NONE
            10'd271: q <= 354'hc09a26900000000000ffffff0000000fc000000000ffffff0000000fc000000c2afc1fff0000000fc0a0000;
            // rsr T0, #0 | lea T2, [FLAT:DI]a | ctr.a CX ; count NONE
            10'd272: q <= 354'hc09c66900000000c2afc1fff0000000fc0a0000a322bffc70000106fc520000bd823ffff4800000fc020000;
            // ctr.a CX ; count NONE
            10'd273: q <= 354'hc09ae6900000000000ffffff0000000fc000000000ffffff0000000fc000000c2afc1fff0000000fc0a0000;
            // ctr.a CX ; count NONE
            10'd274: q <= 354'hc09aa6900000000000ffffff0000000fc000000000ffffff0000000fc000000c2afc1fff0000000fc0a0000;
            // and.d T1, DX, #K | ctr.a CX ; count NONE k=0xffff
            10'd275: q <= 354'hc09f6690000ffff000ffffff0000000fc000000c2afc1fff0000000fc0a0000848242fff4000000fc080000;
            // and.d T1, DX, #K | ctr.a CX ; count NONE k=0xffff
            10'd276: q <= 354'hc0a06690000ffff000ffffff0000000fc000000c2afc1fff0000000fc0a0000848242fff4000000fc080000;
            // load.v T0, [OP]
            10'd279: q <= 354'h81c0000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc020000;
            // lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d
            10'd291: q <= 354'h924000000000090827ffcb0200147fc46a00090823ffff02000c0fc020000a322fffff0000080fc020000;
            // lea T0, [OP] | mov.w REG, T0 ; end
            10'd292: q <= 354'h1400000000000000000ffffff0000000fc00000090682023f0000000fc060000a3223ffff0000080fc020000;
            // store.w [OP], SEGR ; end
            10'd293: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000906fff8ff00000a0fc060000;
            // load.w T1, [OP] ; goto MOVTS
            10'd294: q <= 354'h9180000000000000ffffff0000000fc000000000ffffff0000000fc00000090827ffff02000c0fc060000;
            // load.v T0, [SS:SP]s | add.s SP, SP, #PS | store.v [OP], T0 ; end
            10'd296: q <= 354'h1400000000000000902fff23f00000a0fc02000080c104fff5000000fc0c000090823ffc40200142fc620000;
            // load.o T0, [OP]
            10'd307: q <= 354'h8740000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc000000;
            // bsf.v/z REG, REG, [OP] ; end
            10'd316: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000af2820fff02024c0fc020000;
            // bsr.v/z REG, REG, [OP] ; end
            10'd317: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b02820fff02024c0fc020000;
            // lea T1, [OP] | bto.v T0, REG
            10'd318: q <= 354'h83c0000000000000ffffff0000000fc000000ae223f83f0000000fc020000a3227ffff0000080fc020000;
            // lea T1, [OP] | bto.v T0, REG
            10'd319: q <= 354'h8400000000000000ffffff0000000fc000000ae223f83f0000000fc020000a3227ffff0000080fc020000;
            // lea T1, [OP] | bto.v T0, REG
            10'd320: q <= 354'h8480000000000000ffffff0000000fc000000ae223f83f0000000fc020000a3227ffff0000080fc020000;
            // lea T1, [OP] | bto.v T0, REG
            10'd321: q <= 354'h8500000000000000ffffff0000000fc000000ae223f83f0000000fc020000a3227ffff0000080fc020000;
            // load.o T0, [OP] | xor.o T2, T0, AX
            10'd323: q <= 354'h8840000000000000ffffff0000000fc00000086028803f0000000fc00000090823ffff02000c0fc000000;
            // lea T6, [OP] | load.d T0, [OP] | load.d T1, [DSO:T6+4]d
            10'd324: q <= 354'h88c000000000090827ffce0200147fc48904090823ffff02000c0fc080000a323bffff0000080fc020000;
            // load.v T0, [OP]
            10'd326: q <= 354'h8180000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc020000;
            // load.v T0, [OP]
            10'd339: q <= 354'h8640000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc020000;
            // load.v T0, [OP]
            10'd340: q <= 354'h8680000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc020000;
            // load.o T0, [OP]
            10'd345: q <= 354'h87c0000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc000000;
            // rsr T0, #GDTL
            10'd360: q <= 354'ha2c0000000000000ffffff0000000fc000000000ffffff0000000fc000000bd823ffff4800000fc020210;
            // rsr T0, #IDTL
            10'd361: q <= 354'ha340000000000000ffffff0000000fc000000000ffffff0000000fc000000bd823ffff4800000fc020230;
            // lea T2, [OP] | load.w T0, [OP] | load.d T1, [DSO:T2+2]d ; if d32 LGDT1
            10'd362: q <= 354'h40a3e900000000090827ffca0200147fc48902090823ffff02000c0fc060000a322bffff0000080fc020000;
            // lea T2, [OP] | load.w T0, [OP] | load.d T1, [DSO:T2+2]d ; if d32 LIDT1
            10'd363: q <= 354'h40a4a930000000090827ffca0200147fc48902090823ffff02000c0fc060000a322bffff0000080fc020000;
            // rsr T0, #CR0
            10'd364: q <= 354'ha1c0000000000000ffffff0000000fc000000000ffffff0000000fc000000bd823ffff4800000fc020180;
            // load.w T1, [OP] ; goto LMSW1
            10'd365: q <= 354'ha200000000000000ffffff0000000fc000000000ffffff0000000fc00000090827ffff02000c0fc060000;
            // rsr T1, #SRM | lea T0, [OP]
            10'd366: q <= 354'ha540000000000000ffffff0000000fc000000a3223ffff0000080fc020000bd827ffff8000000fc020000;
            // load.v T2, [OP]
            10'd367: q <= 354'h8580000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffff02000c0fc020000;
            // load.v T2, [OP]
            10'd368: q <= 354'h85c0000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffff02000c0fc020000;
            // load.v T2, [OP]
            10'd369: q <= 354'h8600000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffff02000c0fc020000;
            // load.v T0, [OP] | push.v #NEXT | jmpr.v T0 ; end
            10'd370: q <= 354'h1400000000000000a22fff23f0000000fc020000902ffffff3000010fc02000090823ffff02000c0fc020000;
            // lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d ; goto FARC
            10'd371: q <= 354'h938000000000090827ffcb0200147fc46a00090823ffff02000c0fc020000a322fffff0000080fc020000;
            // lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d ; goto FARJ
            10'd372: q <= 354'h92c000000000090827ffcb0200147fc46a00090823ffff02000c0fc020000a322fffff0000080fc020000;
            // load.v T0, [OP] | push.v T0 ; end
            10'd373: q <= 354'h1400000000000000000ffffff0000000fc000000902fff23f0000010fc02000090823ffff02000c0fc020000;
            // load.o T0, [OP]
            10'd374: q <= 354'h8100000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc000000;
            // load.o T0, [OP]
            10'd375: q <= 354'h8140000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc000000;
            // load.o T2, [OP]
            10'd376: q <= 354'h8280000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffff02000c0fc000000;
            // load.o T2, [OP]
            10'd377: q <= 354'h8340000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffff02000c0fc000000;
            // load.o T0, [OP]
            10'd378: q <= 354'h86c0000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc000000;
            // load.o T0, [OP]
            10'd379: q <= 354'h8700000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffff02000c0fc000000;
            // div.b T1, T0, #IMB, _ | mulr T2
            10'd512: q <= 354'h8040000000000000ffffff0000000fc000000a822bffff0000000fc020000a94248fff1800000fc040000;
            // mov.b AH, T1 | or.b/ozc T3, T2, T2 | mov.b AX, T2 ; end
            10'd513: q <= 354'h14000000000000009040002bf0000000fc0400008142ca2bf0000e00fc0400009049a627f0000000fc040000;
            // imul.d _, T0, #IMB, _ | mulr T0
            10'd514: q <= 354'h80c0000000000000ffffff0000000fc000000a8223ffff0000000fc020000a78fc8fff1800000fc080000;
            // add.b/ozc T2, T1, T0 | mov.w AX, T2 ; end
            10'd515: q <= 354'h1400000000000000000ffffff0000000fc0000009060002bf0000000fc06000080428923f0000e00fc040000;
            // mul.o AX, AX, T0, DX | mulr?1/ozc DX ; end
            10'd516: q <= 354'h1400000000000000000ffffff0000000fc000000a820bffff0020e00fc020000a600002020000000fc000000;
            // imul.o AX, AX, T0, DX | mulr?1/ozc DX ; end
            10'd517: q <= 354'h1400000000000000000ffffff0000000fc000000a820bffff0020e00fc020000a700002020000000fc000000;
            // imul.v _, REG, T0, REG | mulr/ozc REG ; end
            10'd518: q <= 354'h1400000000000000000ffffff0000000fc000000a8283ffff0000e00fc020000a72fe02200000000fc020000;
            // imul.v _, T0, #IMM, REG | mulr/ozc REG ; end
            10'd519: q <= 354'h1400000000000000000ffffff0000000fc000000a8283ffff0000e00fc020000a72fc8fe00800000fc020000;
            // mov.v AX, T0 | mov.v DX, T1 ; end
            10'd520: q <= 354'h1400000000000000000ffffff0000000fc00000090208227f0000000fc02000090200023f0000000fc020000;
            // mov.b AX, T0 | mov.b AH, T1 ; end
            10'd521: q <= 354'h1400000000000000000ffffff0000000fc0000009049a627f0000000fc04000090400023f0000000fc040000;
            // div.o T0, AX, T2, DX | mulr T1 ; if byte DIVB
            10'd522: q <= 354'h6082e0900000000000ffffff0000000fc000000a8227ffff0000000fc020000a902002820000000fc000000;
            // ; goto DIVV
            10'd523: q <= 354'h8200000000000000ffffff0000000fc000000000ffffff0000000fc000000000ffffff0000000fc000000;
            // ; goto DIVV
            10'd524: q <= 354'h8200000000000000ffffff0000000fc000000000ffffff0000000fc000000000ffffff0000000fc000000;
            // idiv.o T0, AX, T2, DX | mulr T1 ; if byte DIVB
            10'd525: q <= 354'h6083a0900000000000ffffff0000000fc000000a8227ffff0000000fc020000aa02002820000000fc000000;
            // ; goto DIVV
            10'd526: q <= 354'h8200000000000000ffffff0000000fc000000000ffffff0000000fc000000000ffffff0000000fc000000;
            // bt.v/c [DSO:T1+T0*o]a, REG ; end
            10'd527: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc0000009a2fff809040034722520000;
            // load.v T2, [DSO:T1+T0*o]a
            10'd528: q <= 354'h8440000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffc9020014722520000;
            // bts.v/c T3, T2, REG | store.v [DSO:T1+T0*o]a, T3 ; end
            10'd529: q <= 354'h1400000000000000000ffffff0000000fc000000902fff2c9000012722520000ab22ca83f0000200fc020000;
            // load.v T2, [DSO:T1+T0*o]a
            10'd530: q <= 354'h84c0000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffc9020014722520000;
            // btr.v/c T3, T2, REG | store.v [DSO:T1+T0*o]a, T3 ; end
            10'd531: q <= 354'h1400000000000000000ffffff0000000fc000000902fff2c9000012722520000ac22ca83f0000200fc020000;
            // load.v T2, [DSO:T1+T0*o]a
            10'd532: q <= 354'h8540000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffc9020014722520000;
            // btc.v/c T3, T2, REG | store.v [DSO:T1+T0*o]a, T3 ; end
            10'd533: q <= 354'h1400000000000000000ffffff0000000fc000000902fff2c9000012722520000ad22ca83f0000200fc020000;
            // bts.v/c T3, T2, #IMM | store.v [OP], T3 ; end
            10'd534: q <= 354'h1400000000000000000ffffff0000000fc000000902fff2ff00000a0fc020000ab22cafff0800200fc020000;
            // btr.v/c T3, T2, #IMM | store.v [OP], T3 ; end
            10'd535: q <= 354'h1400000000000000000ffffff0000000fc000000902fff2ff00000a0fc020000ac22cafff0800200fc020000;
            // btc.v/c T3, T2, #IMM | store.v [OP], T3 ; end
            10'd536: q <= 354'h1400000000000000000ffffff0000000fc000000902fff2ff00000a0fc020000ad22cafff0800200fc020000;
            // shld.v/ozc T1, T0, REG, CX, #IMM | store.v [OP], T1 ; end
            10'd537: q <= 354'h1400000000000000000ffffff0000000fc000000902fff27f00000a0fc020000b122488010807e00fc020000;
            // shrd.v/ozc T1, T0, REG, CX, #IMM | store.v [OP], T1 ; end
            10'd538: q <= 354'h1400000000000000000ffffff0000000fc000000902fff27f00000a0fc020000b222488010807e00fc020000;
            // rcl.o/oc T1, T0, CX, #IMM | store.o [OP], T1 ; end
            10'd539: q <= 354'h1400000000000000000ffffff0000000fc000000900fff27f00000a0fc0000008a024807f0805a00fc000000;
            // rcr.o/oc T1, T0, CX, #IMM | store.o [OP], T1 ; end
            10'd540: q <= 354'h1400000000000000000ffffff0000000fc000000900fff27f00000a0fc0000008b024807f0805a00fc000000;
            // store.o [OP], REG | mov.o REG, T0 ; end
            10'd541: q <= 354'h1400000000000000000ffffff0000000fc00000090082023f0000000fc000000900fff83f00000a0fc000000;
            // mov.o RM, T1 ; end
            10'd542: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc00000090086127f0000000fc000000;
            // add.o/ozc T1, T0, REG | store.o [OP], T1 | mov.o REG, T0 ; end
            10'd543: q <= 354'h140000000000000090082023f0000000fc000000900fff27f00000a0fc00000080024883f0000e00fc000000;
            // cmov.o?5 AX, AX, T0 ; end
            10'd544: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc0000009b000023f00a2000fc000000;
            // sel.o T1, T0, REG, T2 | cmp.o/ozc AX, T0 | store.o [OP], T1
            10'd545: q <= 354'h8880000000000900fff27f00000a0fc000000870fc023f0000e00fc000000b8024880a0000000fc000000;
            // cmov.o?5 AX, AX, T0 ; end
            10'd546: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc0000009b000023f00a2000fc000000;
            // xor.d T2, T0, AX
            10'd547: q <= 354'h8900000000000000ffffff0000000fc000000000ffffff0000000fc00000086828803f0000000fc080000;
            // xor.d T3, T1, DX | or.d T2, T2, T3 | sel.d T4, T0, BX, T2
            10'd548: q <= 354'h8940000000000b883080ca0000000fc08000081828a2ff0000000fc0800008682c90bf0000000fc080000;
            // sel.d T5, T1, CX, T2
            10'd549: q <= 354'h8980000000000000ffffff0000000fc000000000ffffff0000000fc000000b8834904a0000000fc080000;
            // store.d [OP], T4 | store.d [DSO:T6+4]d, T5 | setz.d/z T2
            10'd550: q <= 354'h89c0000000000b78fff2bf0002400fc080000908fff34e0000127fc489040908fff33f00000a0fc080000;
            // cmov.d?5 AX, AX, T0 | cmov.d?5 DX, DX, T1 ; end
            10'd551: q <= 354'h1400000000000000000ffffff0000000fc0000009b808227f00a2000fc0800009b800023f00a2000fc080000;
            // and.d T0, T0, #K | push.v T0 ; end k=0x00fcffff
            10'd552: q <= 354'h1400000000fcffff000ffffff0000000fc000000902fff23f0000010fc020000848208fff4000000fc080000;
            // and.d T7, T6, #K ; if d32 POPF32 k=0x247700
            10'd553: q <= 354'h408aa2b00247700000ffffff0000000fc000000000ffffff0000000fc0000008483cefff4000000fc080000;
            // and.d T5, EF, #K ; goto POPFX k=0xffff88ff
            10'd554: q <= 354'h8b000ffff88ff000ffffff0000000fc000000000ffffff0000000fc000000848356fff4000000fc080000;
            // and.d T5, EF, #K ; k=0xffda88ff
            10'd555: q <= 354'h8b000ffda88ff000ffffff0000000fc000000000ffffff0000000fc000000848356fff4000000fc080000;
            // add.s SP, SP, #PS | wrf.d/ozc T6 | or.d EF, T5, T7
            10'd556: q <= 354'h8b4000000000081858d3ff0000000fc080000bb8fff3bf0000e00fc08000080c104fff5000000fc0c0000;
            // dfs DF, T6 ; end
            10'd557: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000bc85ff3bf0000000fc020000;
            // trps.v?12 REG, T0, #BR | trps.v?15 REG, T1, #BR ; end
            10'd558: q <= 354'h1400000000000000000ffffff0000000fc000000c32fe027f49e0000fc0200b0c32fe023f4980000fc0200b0;
            // store.w [SS:SP-2]s, AX | store.w [SS:SP-16]s, DI | store.w [SS:SP-4]s, CX
            10'd559: q <= 354'h8c00000000000906fff0440000122fc669fc0906fff1c40000122fc669f00906fff0040000122fc669fe0;
            // store.w [SS:SP-6]s, DX | store.w [SS:SP-8]s, BX | store.w [SS:SP-10]s, SP
            10'd560: q <= 354'h8c40000000000906fff1040000122fc669f60906fff0c40000122fc669f80906fff0840000122fc669fa0;
            // store.w [SS:SP-12]s, BP | store.w [SS:SP-14]s, SI | add.s SP, SP, #-16 ; end
            10'd561: q <= 354'h140000000000000080c104fff4800000fc0c0f00906fff1840000122fc669f20906fff1440000122fc669f40;
            // store.d [SS:SP-4]s, AX | store.d [SS:SP-32]s, DI | store.d [SS:SP-8]s, CX
            10'd562: q <= 354'h8cc0000000000908fff0440000122fc689f80908fff1c40000122fc689e00908fff0040000122fc689fc0;
            // store.d [SS:SP-12]s, DX | store.d [SS:SP-16]s, BX | store.d [SS:SP-20]s, SP
            10'd563: q <= 354'h8d00000000000908fff1040000122fc689ec0908fff0c40000122fc689f00908fff0840000122fc689f40;
            // store.d [SS:SP-24]s, BP | store.d [SS:SP-28]s, SI | add.s SP, SP, #-32 ; end
            10'd564: q <= 354'h140000000000000080c104fff4800000fc0c0e00908fff1840000122fc689e40908fff1440000122fc689e80;
            // load.w T0, [SS:SP]s | load.w T1, [SS:SP+2]s | load.w T2, [SS:SP+4]s
            10'd565: q <= 354'h8d800000000009082bffc40200142fc66904090827ffc40200142fc66902090823ffc40200142fc660000;
            // load.w T3, [SS:SP+8]s | load.w T4, [SS:SP+10]s | load.w T5, [SS:SP+12]s
            10'd566: q <= 354'h8dc000000000090837ffc40200142fc6690c090833ffc40200142fc6690a09082fffc40200142fc669080;
            // load.w T6, [SS:SP+14]s | add.s SP, SP, #16 | mov.w DI, T0
            10'd567: q <= 354'h8e000000000009061c723f0000000fc06000080c104fff4800000fc0c01009083bffc40200142fc6690e0;
            // mov.v SI, T1 | mov.v BP, T2 | mov.v BX, T3
            10'd568: q <= 354'h8e400000000009020c32ff0000000fc0200009021452bf0000000fc02000090218627f0000000fc020000;
            // mov.v DX, T4 | mov.v CX, T5 | mov.v AX, T6 ; end
            10'd569: q <= 354'h14000000000000009020003bf0000000fc02000090204137f0000000fc02000090208233f0000000fc020000;
            // load.d T0, [SS:SP]s | load.d T1, [SS:SP+4]s | load.d T2, [SS:SP+8]s
            10'd570: q <= 354'h8ec00000000009082bffc40200142fc68908090827ffc40200142fc68904090823ffc40200142fc680000;
            // load.d T3, [SS:SP+16]s | load.d T4, [SS:SP+20]s | load.d T5, [SS:SP+24]s
            10'd571: q <= 354'h8f0000000000090837ffc40200142fc68918090833ffc40200142fc6891409082fffc40200142fc689100;
            // load.d T6, [SS:SP+28]s | add.s SP, SP, #32 | mov.d DI, T0 ; goto POPAX
            10'd572: q <= 354'h8e000000000009081ff23f0000000fc08000080c104fff4800000fc0c02009083bffc40200142fc6891c0;
            // mov.v BP, T0 ; end
            10'd573: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc00000090214523f0000000fc020000;
            // sub.s T3, SP, #PS | store.v [SS:T3]s, BP | mov.d T0, BP
            10'd574: q <= 354'h8fc000000000090823f17f0000000fc080000902fff14b0000122fc62000085c2c4fff5000000fc0c0000;
            // mov.d T1, T3 | dec.d T7, T7 | ctr.d T7 ; count ENTERX
            10'd575: q <= 354'hc09024200000000c28fcffff0000000fc0800009283cffff0000000fc08000090827f2ff0000000fc080000;
            // sub.s T0, T0, #PS | load.v T2, [SS:T0]s | sub.s T3, T3, #PS
            10'd576: q <= 354'h904000000000085c2cbfff5000000fc0c00009082bffc80200142fc62000085c208fff5000000fc0c0000;
            // store.v [SS:T3]s, T2 ; loop ENTERL else ENTERX
            10'd577: q <= 354'h10190a4000000000000ffffff0000000fc000000000ffffff0000000fc000000902fff28b0000122fc620000;
            // sub.s T3, T3, #PS | store.v [SS:T3]s, T1
            10'd578: q <= 354'h90c0000000000000ffffff0000000fc000000902fff24b0000122fc62000085c2cbfff5000000fc0c0000;
            // sub.s SP, T3, #IMZ | mov.s BP, T1 ; end
            10'd579: q <= 354'h1400000000000000000ffffff0000000fc00000090c14527f0000000fc0c000085c10bfff1000000fc0c0000;
            // sub.s T3, SP, #PS | store.v [SS:T3]s, BP | mov.d T1, T3 ; goto ENTERC
            10'd580: q <= 354'h90c000000000090827f2ff0000000fc080000902fff14b0000122fc62000085c2c4fff5000000fc0c0000;
            // add.s SP, T1, #IMZ | jmpr.v T0 ; end
            10'd581: q <= 354'h1400000000000000000ffffff0000000fc000000a22fff23f0000000fc02000080c109fff1000000fc0c0000;
            // shl.d T2, T1, #4 | mov.d SEGR, T1 | wsr T2, #SRR ; after end
            10'd582: q <= 354'h11400000000000000be8fff2bf6800000fc0200009088ff27f0000000fc0800008c8289fff4800000fc080040;
            // and.d T1, T1, #K | add.s SP, SP, #PS ; k=0xffff
            10'd583: q <= 354'h920000000ffff000ffffff0000000fc00000080c104fff5000000fc0c0000848249fff4000000fc080000;
            // shl.d T2, T1, #4 | mov.d SEGO, T1 | wsr T2, #SRO ; after end
            10'd584: q <= 354'h11400000000000000be8fff2bf7000000fc02000090893f27f0000000fc0800008c8289fff4800000fc080040;
            // shl.d T2, T1, #4
            10'd585: q <= 354'h9280000000000000ffffff0000000fc000000000ffffff0000000fc0000008c8289fff4800000fc080040;
            // mov.v REG, T0 | mov.d SEGL, T1 | wsr T2, #SRL ; after end
            10'd586: q <= 354'h11400000000000000be8fff2bf7800000fc02000090897f27f0000000fc08000090282023f0000000fc020000;
            // rsr T3, #9 | shl.d T2, T1, #4
            10'd587: q <= 354'h9300000000000000ffffff0000000fc0000008c8289fff4800000fc080040bd82fffff4800000fc020090;
            // trps.d?2 T3, T0, #GP | mov.d CS, T1 | wsr T2, #1 ; after
            10'd588: q <= 354'h10009340000000000be8fff2bf4800000fc02001090847f27f0000000fc080000c38fcb23f4840000fc080080;
            // jmpf.v T0 ; end
            10'd589: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c72fff23f0000000fc020000;
            // rsr T3, #9 | shl.d T2, T1, #4
            10'd590: q <= 354'h93c0000000000000ffffff0000000fc0000008c8289fff4800000fc080040bd82fffff4800000fc020090;
            // trps.d?2 T3, T0, #GP | push.v CS | push.v #NEXT
            10'd591: q <= 354'h9400000000000902ffffff3000010fc020000902fff47f0000010fc020000c38fcb23f4840000fc080080;
            // mov.d CS, T1 | wsr T2, #1 ; after
            10'd592: q <= 354'h10009440000000000000ffffff0000000fc000000be8fff2bf4800000fc02001090847f27f0000000fc080000;
            // jmpf.v T0 ; end
            10'd593: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c72fff23f0000000fc020000;
            // rsr T3, #9 | and.d T1, T1, #K | shl.d T2, T1, #4 ; k=0xffff
            10'd594: q <= 354'h94c000000ffff8c8289fff4800000fc080040848249fff4000000fc080000bd82fffff4800000fc020090;
            // trps.d?2 T3, T0, #GP | add.s T4, T4, #PS
            10'd595: q <= 354'h9500000000000000ffffff0000000fc00000080c30cfff5000000fc0c0000c38fcb23f4840000fc080080;
            // add.s SP, T4, #PS | mov.d CS, T1 | wsr T2, #1 ; after
            10'd596: q <= 354'h10009540000000000be8fff2bf4800000fc02001090847f27f0000000fc08000080c10cfff5000000fc0c0000;
            // jmpf.v T0 ; end
            10'd597: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c72fff23f0000000fc020000;
            // rsr T3, #9 | and.d T1, T1, #K | shl.d T2, T1, #4 ; k=0xffff
            10'd598: q <= 354'h95c000000ffff8c8289fff4800000fc080040848249fff4000000fc080000bd82fffff4800000fc020090;
            // trps.d?2 T3, T0, #GP | load.v T6, [SS:T5+PS]s | add.s T4, T5, #PS
            10'd599: q <= 354'h960000000000080c30dfff5000000fc0c00009083bffcd0200142fc62a000c38fcb23f4840000fc080080;
            // and.d T7, T6, #K ; if d32 IRET32 k=0x257700
            10'd600: q <= 354'h409665a00257700000ffffff0000000fc000000000ffffff0000000fc0000008483cefff4000000fc080000;
            // and.d T5, EF, #K ; goto IRETX k=0xffff88ff
            10'd601: q <= 354'h96c00ffff88ff000ffffff0000000fc000000000ffffff0000000fc000000848356fff4000000fc080000;
            // and.d T5, EF, #K ; k=0xffda88ff
            10'd602: q <= 354'h96c00ffda88ff000ffffff0000000fc000000000ffffff0000000fc000000848356fff4000000fc080000;
            // add.s SP, T4, #PS | wrf.d/ozc T6 | or.d EF, T5, T7 ; drain
            10'd603: q <= 354'h800970000000000081858d3ff0000000fc080000bb8fff3bf0000e00fc08000080c10cfff5000000fc0c0000;
            // dfs DF, T6 | mov.d CS, T1 | wsr T2, #1 ; after
            10'd604: q <= 354'h10009740000000000be8fff2bf4800000fc02001090847f27f0000000fc080000bc85ff3bf0000000fc020000;
            // jmpf.v T0 ; end
            10'd605: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c72fff23f0000000fc020000;
            // nop ; end
            10'd606: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc0000008e2ffffff0000000fc020000;
            // mov.d T5, #4 | mov.d T6, #NEXT ; goto DELIVER
            10'd607: q <= 354'h9800000000000000ffffff0000000fc0000009083bffff3000000fc08000090837ffff4800000fc080040;
            // rsr T2, #IDTB | shl.d T0, T5, #2 | add.d T4, T0, #3
            10'd608: q <= 354'h9840000000000808308fff4800000fc0800308c820dfff4800000fc080020bd82bffff4800000fc020220;
            // rsr T3, #IDTL | rdf.d T7, EF | add.d T2, T2, T0
            10'd609: q <= 354'h988000000000080828a23f0000000fc080000ba83ff5bf0007000fc080000bd82fffff4800000fc020230;
            // trps.d?2 T3, T4, #GP | load.d T1, [FLAT:T2]d
            10'd610: q <= 354'h98c0000000000000ffffff0000000fc00000090827ffca0200146fc480000c38fcb33f4840000fc080080;
            // rsr T3, #9 | shr.d T4, T1, #16 | shl.d T0, T4, #4
            10'd611: q <= 354'h99000000000008c820cfff4800000fc0800408d8309fff4800000fc080100bd82fffff4800000fc020090;
            // and.d T1, T1, #K | trps.d?2 T3, T1, #GP ; k=0xffff
            10'd612: q <= 354'h994000000ffff000ffffff0000000fc000000c38fcb27f4840000fc080080848249fff4000000fc080000;
            // store.w [SS:SP-2]s, T7 | store.w [SS:SP-4]s, CS | store.w [SS:SP-6]s, T6
            10'd613: q <= 354'h9980000000000906fff3840000122fc669fa0906fff4440000122fc669fc0906fff3c40000122fc669fe0;
            // add.s SP, SP, #-6 | mov.d CS, T4 | wsr T0, #1 ; after
            10'd614: q <= 354'h100099c0000000000be8fff23f4800000fc02001090847f33f0000000fc08000080c104fff4800000fc0c0fa0;
            // and.d EF, EF, #K | jmpf.w T1 ; end k=0xfffafcff
            10'd615: q <= 354'h14000000fffafcff000ffffff0000000fc000000c76fff27f0000000fc060000848596fff4000000fc080000;
            // mov.o AX, [DSO:SI]a | step.a SI, SI, DF, #LOG | dec.a CX, CX ; loop LODSL done
            10'd616: q <= 354'h501002680000000092a041fff0000000fc0a0000b9a1865ff6000000fc0a0000900000fc60200147fc500000;
            // nop ; end
            10'd617: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc0000008e2ffffff0000000fc020000;
            // store.o [ES:DI]a, AX | step.a DI, DI, DF, #LOG | dec.a CX, CX ; loop STOSL done
            10'd618: q <= 354'h5010026a0000000092a041fff0000000fc0a0000b9a1c75ff6000000fc0a0000900fff0070000120fc500000;
            // cmp.o/ozc AX, [ES:DI]a | step.a DI, DI, DF, #LOG | dec.a CX, CX
            10'd619: q <= 354'h9b0000000000092a041fff0000000fc0a0000b9a1c75ff6000000fc0a0000870fc0fc70200f40fc500000;
            // jccr.d?rep #NEXT ; loop SCASL done
            10'd620: q <= 354'h5010026b00000000000ffffff0000000fc000000000ffffff0000000fc000000c69ffffff300a000fc080000;
            // step.a DI, DI, DF, #LOG ; end
            10'd621: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b9a1c75ff6000000fc0a0000;
            // load.o T0, [DSO:SI]a | cmp.o/ozc T0, [ES:DI]a | step.a SI, SI, DF, #LOG
            10'd622: q <= 354'h9bc0000000000b9a1865ff6000000fc0a0000870fc8fc70200f40fc50000090823ffc60200147fc500000;
            // step.a DI, DI, DF, #LOG | dec.a CX, CX | jccr.d?rep #NEXT ; loop CMPSL done
            10'd623: q <= 354'h5010026e00000000c69ffffff300a000fc08000092a041fff0000000fc0a0000b9a1c75ff6000000fc0a0000;
            // step.a DI, DI, DF, #LOG ; end
            10'd624: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000b9a1c75ff6000000fc0a0000;
            // rsr T1, #SRM | lea T3, [FLAT:SI]a | inc.d T4, DF ; if !three MOVSL
            10'd625: q <= 354'h749ca7900000000918317fff0000000fc080000a322fffc60000106fc520000bd827ffff8000000fc020000;
            // add.d T2, T2, T0 | add.d T3, T3, T1 ; if slow MOVSL
            10'd626: q <= 354'h689ce7900000000000ffffff0000000fc0000008082cb27f0000000fc08000080828a23f0000000fc080000;
            // sub.d T2, T2, T3 | dec.d T2, T2 | sel.d T2, T2, #0, T4
            10'd627: q <= 354'h9d00000000000b8828afcc4800000fc08000092828afff0000000fc08000085828a2ff0000000fc080000;
            // tsts.a?2 T2, #11 | mov.d T5, #2 | mov.d T6, #3 ; test MOVSL
            10'd628: q <= 354'h809d679000000009083bffff4800000fc08003090837ffff4800000fc080020bfafcafff4840000fc0a00b0;
            // load.o T0, [DSO:SI]a | load.o T1, [DSO:SI+DF*o]a | load.o T3, [DSO:SI+T5*o]a ; multi
            10'd629: q <= 354'h2009d800000000009082fffc602001473650000090827ffc602001475e50000090823ffc60200147fc500000;
            // store.o [ES:DI]a, T0 | store.o [ES:DI+DF*o]a, T1 | store.o [ES:DI+T5*o]a, T3 ; multi
            10'd630: q <= 354'h2009dc0000000000900fff2c7000012036500000900fff24700001205e500000900fff2070000120fc500000;
            // step.a SI, SI, T6, #LOG | step.a DI, DI, T6, #LOG | sub.a CX, CX, #3 ; loop MOVSN dec=3 done
            10'd631: q <= 354'h503002780000000085a041fff4800000fc0a0030b9a1c73bf6000000fc0a0000b9a1863bf6000000fc0a0000;
            // ; if three MOVSG
            10'd632: q <= 354'h709e67500000000000ffffff0000000fc000000000ffffff0000000fc000000000ffffff0000000fc000000;
            // load.o T0, [DSO:SI]a | store.o [ES:DI]a, T0 | step.a SI, SI, DF, #LOG
            10'd633: q <= 354'h9e80000000000b9a1865ff6000000fc0a0000900fff2070000120fc50000090823ffc60200147fc500000;
            // step.a DI, DI, DF, #LOG | dec.a CX, CX ; loop MOVSL done
            10'd634: q <= 354'h5010027900000000000ffffff0000000fc00000092a041fff0000000fc0a0000b9a1c75ff6000000fc0a0000;
            // load.o T0, [IO:T1]d
            10'd635: q <= 354'h9f00000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffc902001c6fc400000;
            // store.o [ES:DI]a, T0 | step.a DI, DI, DF, #LOG ; end
            10'd636: q <= 354'h1400000000000000000ffffff0000000fc000000b9a1c75ff6000000fc0a0000900fff2070000120fc500000;
            // load.o T2, [ES:DI]a
            10'd637: q <= 354'h9f80000000000000ffffff0000000fc000000000ffffff0000000fc0000009082bffc70200140fc500000;
            // load.o T0, [IO:T1]d
            10'd638: q <= 354'h9fc0000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffc902001c6fc400000;
            // store.o [ES:DI]a, T0 | step.a DI, DI, DF, #LOG | dec.a CX, CX ; loop INSL done
            10'd639: q <= 354'h5010027d0000000092a041fff0000000fc0a0000b9a1c75ff6000000fc0a0000900fff2070000120fc500000;
            // store.o [IO:T1]d, T0 | step.a SI, SI, DF, #LOG ; end
            10'd640: q <= 354'h1400000000000000000ffffff0000000fc000000b9a1865ff6000000fc0a0000900fff20900001a6fc400000;
            // load.o T0, [DSO:SI]a
            10'd641: q <= 354'ha080000000000000ffffff0000000fc000000000ffffff0000000fc00000090823ffc60200147fc500000;
            // store.o [IO:T1]d, T0 | step.a SI, SI, DF, #LOG | dec.a CX, CX ; loop OUTSL done
            10'd642: q <= 354'h501002810000000092a041fff0000000fc0a0000b9a1865ff6000000fc0a0000900fff20900001a6fc400000;
            // resume.d #NEXT ; end
            10'd643: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c79ffffff3000000fc080000;
            // and.d T0, T0, #-9 | wsr T0, #CR0 ; drain after
            10'd644: q <= 354'h1800a140000000000000ffffff0000000fc000000be8fff23f4800000fc020180848208fff4800000fc080f70;
            // resume.d #NEXT ; end
            10'd645: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c79ffffff3000000fc080000;
            // mov.v RM, T0 ; end
            10'd646: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc00000090286123f0000000fc020000;
            // store.w [OP], T0 ; end
            10'd647: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000906fff23f00000a0fc060000;
            // rsr T0, #CR0 | and.d T1, T1, #15
            10'd648: q <= 354'ha240000000000000ffffff0000000fc000000848249fff4800000fc0800f0bd823ffff4800000fc020180;
            // and.d T2, T0, #-15 | or.d T2, T2, T1 | wsr T2, #CR0 ; drain after
            10'd649: q <= 354'h1800a280000000000be8fff2bf4800000fc02018081828a27f0000000fc080000848288fff4800000fc080f10;
            // resume.d #NEXT ; end
            10'd650: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c79ffffff3000000fc080000;
            // rsr T1, #GDTB | lea T2, [OP]
            10'd651: q <= 354'ha300000000000000ffffff0000000fc000000a322bffff0000080fc020000bd827ffff4800000fc020200;
            // store.w [OP], T0 | store.d [DSO:T2+2]d, T1 ; end
            10'd652: q <= 354'h1400000000000000000ffffff0000000fc000000908fff24a0000127fc489020906fff23f00000a0fc060000;
            // rsr T1, #IDTB | lea T2, [OP]
            10'd653: q <= 354'ha380000000000000ffffff0000000fc000000a322bffff0000080fc020000bd827ffff4800000fc020220;
            // store.w [OP], T0 | store.d [DSO:T2+2]d, T1 ; end
            10'd654: q <= 354'h1400000000000000000ffffff0000000fc000000908fff24a0000127fc489020906fff23f00000a0fc060000;
            // and.d T1, T1, #K ; k=0xffffff
            10'd655: q <= 354'ha400000ffffff000ffffff0000000fc000000000ffffff0000000fc000000848249fff4000000fc080000;
            // wsr T0, #GDTL
            10'd656: q <= 354'ha440000000000000ffffff0000000fc000000000ffffff0000000fc000000be8fff23f4800000fc020210;
            // wsr T1, #GDTB ; drain after end
            10'd657: q <= 354'h19400000000000000000ffffff0000000fc000000000ffffff0000000fc000000be8fff27f4800000fc020200;
            // and.d T1, T1, #K ; k=0xffffff
            10'd658: q <= 354'ha4c0000ffffff000ffffff0000000fc000000000ffffff0000000fc000000848249fff4000000fc080000;
            // wsr T0, #IDTL
            10'd659: q <= 354'ha500000000000000ffffff0000000fc000000000ffffff0000000fc000000be8fff23f4800000fc020230;
            // wsr T1, #IDTB ; drain after end
            10'd660: q <= 354'h19400000000000000000ffffff0000000fc000000000ffffff0000000fc000000be8fff27f4800000fc020220;
            // add.d T0, T0, T1 | wsr T0, #INVLPG ; drain after
            10'd661: q <= 354'h1800a580000000000000ffffff0000000fc000000be8fff23f4800000fc0201d080820827f0000000fc080000;
            // resume.d #NEXT ; end
            10'd662: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc000000c79ffffff3000000fc080000;
            // mov.d T5, #VEC | mov.d T6, #NEXT
            10'd1023: q <= 354'h9800000000000000ffffff0000000fc0000009083bffff3000000fc08000090837ffff3800000fc080000;
            default: q <= 354'h1400000000000000000ffffff0000000fc000000000ffffff0000000fc0000008e2ffffff0000000fc020001;
        endcase
endmodule
