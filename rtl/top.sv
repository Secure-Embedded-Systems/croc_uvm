module top import croc_pkg::*;  #() (
									 input logic clk_i,
									 input logic rst_ni,
									 input 		 sbr_obi_req_t cordic_obi_req_i, // User Sbr (rsp_o), Croc Mgr (req_i)
									 output 	 sbr_obi_rsp_t cordic_obi_rsp_o
									 );
   
   cordichw #(
			  .ObiCfg    ( SbrObiCfg     ),
			  .obi_req_t ( sbr_obi_req_t ),
			  .obi_rsp_t ( sbr_obi_rsp_t )
			  ) i_cordichw(
						   .clk_i,
						   .rst_ni,
						   .obi_req_i ( cordic_obi_req_i ),
						   .obi_rsp_o ( cordic_obi_rsp_o )
						   );
   
endmodule
