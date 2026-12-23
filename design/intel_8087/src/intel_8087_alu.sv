// VARIANT: 0 = 8087, 1 = 80287 (identical numerics), 2 = 80387 (IEEE 754
// rules of 387PRM App. C; see design/intel_80387/intel_80387dx/spec).
module intel_8087_alu #(
    parameter int VARIANT = 0
) (
    input logic enable_i,
    input logic [79:0] a_i, b_i,
    input logic [3:0] op_i,
    input logic [15:0] control_i,
    output logic [79:0] result_o,
    output logic [5:0] exceptions_o,
    output logic rounded_up_o,
    output logic [3:0] condition_o
);
`include "intel_8087_math.svh"
    integer ea, eb, exponent, precision, delta, scale;
    logic sa, sb, sign_value;
    logic [63:0] ma, mb;
    logic [130:0] va, vb, magnitude, numerator, quotient, remainder_value;
    logic [127:0] product;
    logic [65:0] sqrt_remainder, trial;
    logic [63:0] root;
    logic [86:0] packed_value, integer_value, wrapped_value;
    // Operands before normalization, for 8087/80287 unnormal arithmetic.
    integer ea_raw, eb_raw;
    logic [63:0] ma_raw, mb_raw;
    logic una, unb, a_larger, b_larger, raw;
    logic invalid, infinity_result, zero_result, bypass;
    logic affine, uses_b, snan_in;
    logic [79:0] qa, qb;
    logic unused_control;
    assign unused_control = ^{control_i[15:13],control_i[7:5],control_i[2:0],integer_value[79:64],wrapped_value[84:80]};
    // 8087/80287 unnormal result: as fp_pack, but without normalization (Intel
    // 121586-001 table S-25). Bit 66 of the magnitude is the integer bit.
    function automatic logic [86:0] pack_unnormal(input logic sign_bit,
        input integer exponent_value, input logic [130:0] magnitude_value,
        input logic [1:0] rc, input integer bits_kept);
        integer exp_value, discard;
        logic [130:0] value, tail_mask, kept;
        logic guard_bit, sticky_bit, inexact, increment, tiny;
        logic [5:0] flags;
        logic [79:0] result;
        begin
            value=magnitude_value; exp_value=exponent_value; flags=0;
            if(value[67]) begin value=fp_shr(value,1); exp_value=exp_value+1; end
            tiny=exp_value<-16382;
            if(tiny) begin value=fp_shr(value,-16382-exp_value); exp_value=-16382; end
            discard=67-bits_kept;
            tail_mask={131{1'b1}}>>(131-discard);
            guard_bit=value[discard-1];
            sticky_bit=(value&(tail_mask>>1))!=0;
            inexact=(value&tail_mask)!=0;
            kept=value>>discard;
            case(rc)
                0:increment=guard_bit&&(sticky_bit||kept[0]);
                1:increment=sign_bit&&inexact;
                2:increment=!sign_bit&&inexact;
                default:increment=0;
            endcase
            kept=kept+{130'd0,increment};
            if(kept[bits_kept]) begin kept=kept>>1; exp_value=exp_value+1; end
            value=kept<<(64-bits_kept);
            flags[5]=inexact; flags[4]=tiny;
            if(exp_value>16383) begin
                // Table S-33: directed rounding away from infinity keeps the
                // unnormal significand with the largest exponent.
                flags[3]=1; flags[5]=1;
                if((rc==1&&!sign_bit)||(rc==2&&sign_bit)) result={sign_bit,15'h7ffe,value[63:0]};
                else result={sign_bit,15'h7fff,64'h8000000000000000};
            end else if(tiny&&!value[63]) result={sign_bit,15'd0,value[63:0]};
            else result={sign_bit,15'(exp_value+16383),value[63:0]};
            pack_unnormal={increment,flags,result};
        end
    endfunction
    always_comb begin
        ea=(a_i[78:64]==0?1:int'({1'b0,a_i[78:64]}))-16383;
        eb=(b_i[78:64]==0?1:int'({1'b0,b_i[78:64]}))-16383;
        ma=a_i[63:0]; mb=b_i[63:0]; sa=a_i[79]; sb=b_i[79];
        va=0; vb=0; magnitude=0; numerator=0; quotient=0; remainder_value=0;
        product=0; root=0; sqrt_remainder=0; trial=0; packed_value=0; integer_value=0;wrapped_value=0;
        exponent=ea; sign_value=sa; delta=0; scale=0;
        ea_raw=ea; eb_raw=eb; ma_raw=ma; mb_raw=mb;
        una=VARIANT!=2&&!ma[63]&&!fp_zero(a_i); unb=VARIANT!=2&&!mb[63]&&!fp_zero(b_i);
        a_larger=0; b_larger=0; raw=0;
        invalid=0; infinity_result=0; zero_result=0; bypass=0;
        // The 80387 supports only affine closure (387PRM App. C.3).
        affine=VARIANT==2 ? 1'b1 : control_i[12];
        uses_b=op_i!=4&&op_i!=5;
        snan_in=0; qa=0; qb=0;
        result_o=FP_INDEF; exceptions_o=0; rounded_up_o=0; condition_o=0;
        // ASSUMPTION: reserved PC=01 uses 64 bits; excluded from compatibility.
        precision=control_i[9:8]==0 ? 24 : (control_i[9:8]==2 ? 53:64);
        if(enable_i) begin
        if(a_i[78:64]==0 && ma!=0) exceptions_o[1]=1;
        if(b_i[78:64]==0 && mb!=0 && op_i!=4 && op_i!=5) exceptions_o[1]=1;
        // Normalize denormal significands before arithmetic.
        for(integer k=0;k<63;k=k+1) begin
            if(ma!=0&&!ma[63]) begin ma=ma<<1; ea=ea-1; end
            if(mb!=0&&!mb[63]) begin mb=mb<<1; eb=eb-1; end
        end
        if(op_i==2) sb=!sb;
        exponent=ea;
        case(op_i)
            0,2:begin
                // Table S-25: the operand with the larger absolute value
                // decides whether an 8087/80287 result is normalized.
                a_larger=ma!=0&&(mb==0||ea>eb||(ea==eb&&ma>mb));
                b_larger=mb!=0&&(ma==0||eb>ea||(ea==eb&&mb>ma));
                raw=a_larger ? una:(b_larger ? unb:(una||unb));
                if(raw) begin
                    exponent=ea_raw>eb_raw?ea_raw:eb_raw;
                    va=fp_shr({64'd0,ma_raw,3'd0},exponent-ea_raw);
                    vb=fp_shr({64'd0,mb_raw,3'd0},exponent-eb_raw);
                end else begin
                    exponent=(mb==0||(ma!=0&&ea>eb))?ea:eb;
                    va=fp_shr({64'd0,ma,3'd0},exponent-ea);
                    vb=fp_shr({64'd0,mb,3'd0},exponent-eb);
                end
                if(sa==sb) magnitude=va+vb;
                else if(va>vb) magnitude=va-vb;
                else begin magnitude=vb-va; sign_value=sb; end
                if(magnitude==0) begin
                    sign_value=(sa==sb)?sa:(control_i[11:10]==1);
                    // ASSUMPTION: X-X is a true zero for unnormals too (table
                    // S-26 makes no distinction); pseudo-zeros keep theirs.
                    if(ma!=0) raw=0;
                end
                infinity_result=fp_inf(a_i)||fp_inf(b_i);
                if(fp_inf(a_i)&&fp_inf(b_i)&&(!affine||sa!=sb)) invalid=1;
                if(fp_inf(b_i)&&!fp_inf(a_i)) sign_value=sb;
            end
            1:begin
                // ASSUMPTION: an unnormal product is not normalized and its
                // exponent is the sum of the operands' (table S-25). A total
                // of more than 64 leading zeros then gives a pseudo-zero, as
                // the manual says (printed page S-70).
                raw=una||unb;
                sign_value=sa^sb; exponent=raw ? ea_raw+eb_raw:ea+eb;
                product={64'd0,(raw ? ma_raw:ma)}*{64'd0,(raw ? mb_raw:mb)};
                if(VARIANT!=2) zero_result=fp_zero(a_i)||fp_zero(b_i);
                magnitude=fp_shr({3'd0,product},60);
                infinity_result=fp_inf(a_i)||fp_inf(b_i);
                if(infinity_result&&(fp_zero(a_i)||fp_zero(b_i))) invalid=1;
            end
            3:begin
                raw=una; // an unnormal dividend gives an unnormal quotient
                sign_value=sa^sb; exponent=(raw ? ea_raw:ea)-eb;
                numerator={1'b0,(raw ? ma_raw:ma),66'd0};
                if(mb!=0) begin
                    quotient=numerator/{67'd0,mb};
                    remainder_value=numerator%{67'd0,mb};
                    magnitude=quotient|{130'd0,(remainder_value!=0)};
                end
                infinity_result=fp_inf(a_i)||fp_zero(b_i);
                // A pseudo-zero dividend acts as a true zero (page S-72).
                zero_result=fp_inf(b_i)||ma==0;
                if(fp_zero(b_i)&&ma!=0&&!fp_inf(a_i)) begin
                    exceptions_o[2]=1;
                    // 80387: a zero divide does not also report D (host
                    // oracle; spec N6 precedence).
                    if(VARIANT==2) exceptions_o[1]=0;
                end
                // The 8087/80287 reject denormal and unnormal divisors; the
                // 80387 normalizes denormals (387PRM App. C.2).
                if((fp_inf(a_i)&&fp_inf(b_i)) || (ma==0&&fp_zero(b_i)) ||
                    (VARIANT!=2&&((b_i[78:64]==0&&b_i[63:0]!=0)||(!b_i[63]&&!fp_zero(b_i))))) invalid=1;
            end
            4:begin
                invalid=fp_bad(a_i)||(sa&&!fp_zero(a_i)) ||
                    (VARIANT!=2&&a_i[78:64]==0&&!fp_zero(a_i)) || (fp_inf(a_i)&&!affine);
                infinity_result=fp_inf(a_i); zero_result=fp_zero(a_i);
                // Restoring square root, 64 output significand bits plus
                // a remainder-derived rounding decision below.
                numerator={3'd0,ma,64'd0};
                if((ea&1)==0) numerator=numerator>>1;
                exponent=ea>>>1;
                for(integer k=63;k>=0;k=k-1) begin
                    sqrt_remainder=(sqrt_remainder<<2)|{64'd0,numerator[k*2+:2]};
                    trial={root,2'b01};
                    if(sqrt_remainder>=trial) begin
                        sqrt_remainder=sqrt_remainder-trial; root=(root<<1)|64'd1;
                    end else root=root<<1;
                end
                // sqrt(N)-root >= 1/2 iff remainder > root.
                magnitude={64'd0,root,3'd0};
                if(sqrt_remainder>{2'd0,root}) magnitude=magnitude|131'd5;
                else if(sqrt_remainder!=0) magnitude=magnitude|131'd1;
            end
            5:begin
                invalid=fp_bad(a_i); bypass=1; result_o=a_i;
                // 8087/80287: normalize an unnormal or denormal before
                // rounding; a pseudo-zero is a zero (table S-25, page S-72).
                // FRNDINT reports only I and P (table S-19).
                qa=a_i;
                if(una) begin
                    invalid=0; exceptions_o[1]=0;
                    qa=ma==0 ? {sa,79'd0}:{sa,(ea<-16382 ? 15'd1:15'(ea+16383)),ma};
                    result_o=qa;
                end
                if(ea<63&&!fp_inf(a_i)&&!fp_nan(a_i)) begin
                    integer_value=fp_to_integer(qa,control_i[11:10],64);
                    result_o=fp_integer(integer_value[63:0]);
                    if(result_o[78:0]==0) result_o[79]=sa;
                    // FRNDINT has no integer range: a positive value that
                    // rounds up to 2^63 is +2^63, not an int64 overflow
                    // (failure_notes/2026-11-27-x87-zero-denormal-compare.md).
                    if(integer_value[80]&&!sa&&!fp_bad(qa)) begin
                        result_o=80'h403e8000000000000000;
                        integer_value[85:80]=6'b100000; integer_value[86]=1'b1;
                    end
                    // The 80387 keeps the denormal-operand flag (host oracle).
                    exceptions_o=(VARIANT==2 ? exceptions_o : 6'd0)|integer_value[85:80];
                    rounded_up_o=integer_value[86];
                end
            end
            6:begin
                infinity_result=fp_inf(a_i); zero_result=fp_zero(a_i);
                raw=una;
                if(VARIANT==2) begin
                    // 80387 FSCALE: unrestricted scale, truncated toward
                    // zero (387PRM App. C.4); infinite scales follow the
                    // IEEE limits.
                    if(fp_inf(b_i)) begin
                        if((fp_zero(a_i)&&!sb)||(fp_inf(a_i)&&sb)) invalid=1;
                        else if(!sb) infinity_result=!fp_zero(a_i);
                        else zero_result=!fp_inf(a_i);
                    end else if(int'({1'b0,b_i[78:64]})>=16383+20) scale=sb ? -1048576:1048576;
                    else begin
                        integer_value=fp_to_integer(b_i,3,32);
                        scale=int'($signed(integer_value[31:0]));
                    end
                end else begin
                    // Table S-27: only a zero may be scaled by infinity. A
                    // scale outside -2^15..2^15-1 is undefined by the manual.
                    if(fp_inf(b_i)) invalid=!fp_zero(a_i);
                    if(eb>=0&&mb!=0) begin
                        integer_value=fp_to_integer({sb,15'(eb+16383),mb},3,16);
                        scale=int'($signed(integer_value[15:0]));
                    end
                end
                exponent=(raw ? ea_raw:ea)+scale; magnitude={64'd0,(raw ? ma_raw:ma),3'd0};
            end
            7,8:begin
                invalid=fp_bad(b_i)||fp_inf(a_i)||fp_zero(b_i)||(VARIANT!=2&&b_i[78:64]==0)||
                        (VARIANT==2&&fp_bad(a_i));
                bypass=1;
                // An unreduced dividend is returned in normal form: an
                // 80387 pseudo-denormal (host oracle), an 8087/80287 unnormal
                // (table S-25). A tiny result is exact but still reports U
                // when that exception is unmasked (tables S-19, S-6). Y rem
                // infinity is Y itself (table S-27).
                exponent=ea; magnitude={64'd0,ma,3'd0};
                delta=ma==0 ? -2:ea-eb;
                if(op_i==8&&delta<=63&&delta>=-1&&!invalid&&!fp_zero(a_i)&&!fp_inf(b_i)) begin
                    // FPREM1 (80387): IEEE remainder, quotient rounded to
                    // nearest even; exact (387PRM 4.4.10). Units are
                    // 2^(eb-64): A'=ma*2^(delta+1), B'=2*mb.
                    numerator={67'd0,ma}<<(delta+1);
                    quotient=numerator/{66'd0,mb,1'b0};
                    remainder_value=numerator%{66'd0,mb,1'b0};
                    sign_value=sa;
                    if((remainder_value<<1)>{66'd0,mb,1'b0} ||
                       ((remainder_value<<1)=={66'd0,mb,1'b0}&&quotient[0])) begin
                        quotient=quotient+131'd1;
                        remainder_value={66'd0,mb,1'b0}-remainder_value;
                        sign_value=!sa;
                    end
                    if(remainder_value==0) sign_value=sa;
                    exponent=eb+2; magnitude=remainder_value;
                    condition_o={quotient[1],1'b0,quotient[0],quotient[2]};
                end else if(delta>=0&&!invalid) begin
                    // Reduce at most 63 quotient bits per invocation.
                    scale=delta>63 ? delta-63:0;
                    numerator={67'd0,ma}<<(delta-scale);
                    quotient=numerator/{67'd0,mb};
                    remainder_value=numerator%{67'd0,mb};
                    exponent=eb+scale+3; magnitude=remainder_value;
                    // Intel 8087 datasheet table 4a: C3=Q1,C1=Q0,C0=Q2. An
                    // incomplete 80387 reduction clears them (387PRM C.3).
                    condition_o={quotient[1],(delta>63),quotient[0],quotient[2]};
                    if(VARIANT==2&&delta>63) condition_o=4'b0100;
                end
                packed_value=fp_pack(sign_value,exponent,magnitude,3,64,-16382,16383);
                result_o=fp_inf(a_i) ? a_i:packed_value[79:0];
                if(packed_value[84]&&!fp_inf(a_i)&&!fp_inf(b_i)&&(VARIANT!=2||!control_i[4])) begin
                    exceptions_o[4]=1;
                    if(!control_i[4]) begin
                        wrapped_value=fp_pack(sign_value,exponent+24576,magnitude,3,64,-16382,16383);
                        result_o=wrapped_value[79:0];
                    end
                end
            end
            default:begin invalid=1; end
        endcase
        if(VARIANT==2&&(fp_bad(a_i)||(uses_b&&fp_bad(b_i)))) begin
            // 80387: an unsupported format is an invalid operand.
            bypass=1; invalid=1; exceptions_o=0;
        end else if(VARIANT==2&&(fp_nan(a_i)||(uses_b&&fp_nan(b_i)))) begin
            // 80387: only an SNaN raises IE; the result is a quiet NaN. Two
            // NaNs give the larger significand, an SNaN/QNaN pair the QNaN
            // (spec A2).
            qa=a_i; qa[62]=1; qb=b_i; qb[62]=1;
            snan_in=fp_snan(a_i)||(uses_b&&fp_snan(b_i));
            if(fp_nan(a_i)&&uses_b&&fp_nan(b_i)) begin
                if(fp_snan(a_i)!=fp_snan(b_i)) result_o=fp_snan(a_i) ? qb:qa;
                // Equal significands: the host oracle returns the positive
                // NaN (measured; spec A2).
                else if(b_i[63:0]==a_i[63:0]) result_o=(a_i[79]&&!b_i[79]) ? qb:qa;
                else result_o=(b_i[63:0]>a_i[63:0]) ? qb:qa;
            end else result_o=fp_nan(a_i) ? qa:qb;
            bypass=1; invalid=0; exceptions_o=0; exceptions_o[0]=snan_in;
            condition_o=0;
        end else if(fp_nan(a_i)||((op_i!=4&&op_i!=5)&&fp_nan(b_i))) begin
            result_o=fp_nan(a_i)?a_i:b_i;
            if(fp_nan(a_i)&&fp_nan(b_i)&&b_i[78:0]>a_i[78:0]) result_o=b_i;
            // Original 8087 propagates the larger NaN and signals invalid;
            // it does not implement the later quiet-NaN exception exemption.
            bypass=1; exceptions_o[5:2]=0; exceptions_o[0]=1; invalid=0;
        end else if(!bypass) begin
            if(infinity_result) result_o={sign_value,15'h7fff,64'h8000000000000000};
            else if(zero_result) result_o={sign_value,79'd0};
            else begin
                packed_value=raw ?
                    pack_unnormal(sign_value,exponent,magnitude,control_i[11:10],(op_i==6?64:precision)):
                    fp_pack(sign_value,exponent,magnitude,control_i[11:10],
                        (op_i==6?64:precision),-16382,16383);
                // 80387 FSCALE by zero returns a tiny operand as it is, without
                // an underflow (host oracle).
                if(VARIANT==2&&op_i==6&&fp_zero(b_i)) packed_value[84]=0;
                if((packed_value[83]&&!control_i[3])||(packed_value[84]&&!control_i[4])) begin
                    // Intel S-20 table S-6: register traps retain a scaled
                    // result, with the exponent adjusted by 24576.
                    wrapped_value=raw ?
                        pack_unnormal(sign_value,exponent+(packed_value[83]?-24576:24576),
                            magnitude,control_i[11:10],(op_i==6?64:precision)):
                        fp_pack(sign_value,exponent+(packed_value[83]?-24576:24576),
                            magnitude,control_i[11:10],(op_i==6?64:precision),-16382,16383);
                    // 80387 FSCALE beyond the range of the adjusted exponent
                    // gives a signed zero or infinity (387PRM 3.2.5).
                    if(VARIANT==2&&wrapped_value[84]) begin wrapped_value[86]=0; wrapped_value[79:0]={sign_value,79'd0}; end
                    if(VARIANT==2&&wrapped_value[83]) begin wrapped_value[86]=1; wrapped_value[79:0]={sign_value,15'h7fff,64'h8000000000000000}; end
                    packed_value[79:0]=wrapped_value[79:0];
                    packed_value[86]=wrapped_value[86];
                    // The 8087/80287 do not report P with an unmasked
                    // overflow (387PRM App. C.2).
                    packed_value[85]=wrapped_value[85]&&!(VARIANT!=2&&packed_value[83]);
                end
                result_o=packed_value[79:0]; exceptions_o=exceptions_o|packed_value[85:80];
                // 80387 masked underflow needs tininess and loss of accuracy
                // (387PRM App. C.2).
                if(VARIANT==2&&control_i[4]&&!packed_value[85]) exceptions_o[4]=0;
                rounded_up_o=packed_value[86];
            end
        end
        if(invalid) begin
            result_o=FP_INDEF; exceptions_o[0]=1;
            // 80387: an invalid operation reports IE (with D for a denormal
            // operand) but no result exceptions, and no rounding (C1 = 0).
            exceptions_o[5:2]=0; rounded_up_o=0;
            if(VARIANT==2) exceptions_o[1]=0;
        end
        end
    end
endmodule
