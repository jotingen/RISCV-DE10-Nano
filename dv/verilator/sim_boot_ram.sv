module sim_boot_ram (
  input logic clock, wren_a, wren_b,
  input logic [12:0] address_a, address_b,
  input logic [3:0] byteena_a, byteena_b,
  input logic [31:0] data_a, data_b,
  output logic [31:0] q_a, q_b
);
  logic [31:0] words [8192];
  string image;
  integer fd, size;

  initial begin
    foreach (words[i]) words[i] = '0;
    if (!$value$plusargs("boot=%s", image))
      $fatal(1, "Pass +boot=<raw on-chip firmware .bin>");
    fd = $fopen(image, "rb");
    if (fd == 0) $fatal(1, "Cannot open boot image: %s", image);
    // objcopy -O binary starts at the first section (the reset PC, 0x200).
    size = $fread(words, fd, 128);
    if (size == 0 || $fgetc(fd) != -1)
      $fatal(1, "Boot image must fit in on-chip RAM starting at 0x200: %s", image);
    $fclose(fd);
  end

  always @(posedge clock) begin
    q_a <= words[address_a];
    q_b <= words[address_b];
    for (int lane = 0; lane < 4; lane++) begin
      if (wren_a && byteena_a[lane])
        words[address_a][8*lane +: 8] <= data_a[8*lane +: 8];
      if (wren_b && byteena_b[lane])
        words[address_b][8*lane +: 8] <= data_b[8*lane +: 8];
    end
  end
endmodule
