module four_state;
reg drive=0; wire pad; assign pad=drive ? 1'b1 : 1'bz;
initial begin #1; if(pad !== 1'bz) $fatal(1,"Z"); drive=1;
#1; if(pad !== 1'b1) $fatal(1,"one"); $display("FOUR STATE PASS"); $finish; end
endmodule
