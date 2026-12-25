module debounce(
    input clk, 		
	 input reset_n, 
    input idebounce,
    output reg odebounce  
);

parameter NDELAY = 1000000;
parameter NBITS = 20;

reg [NBITS-1:0] count;
reg xnew;
	
always@(posedge clk)
begin
  if(!reset_n)
  begin
    xnew <= 1'b0;
	 odebounce <= 1'b0;
	 count <= 0;
  end
  else if(idebounce != xnew)
  begin
    xnew <= idebounce;
	 count <= 0;
  end
  else if(count == NBITS'(NDELAY))
    odebounce <= xnew;
  else
    count <= count+1;
end
endmodule 