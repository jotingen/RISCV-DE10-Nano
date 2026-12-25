include common/firmware.mk

all: | clean $(OUTDIR)/crt0.o
	$(MAKE) -C lib
	$(MAKE) -C apps
	$(MAKE) -C benchmarks
	$(MAKE) -C bootloader
	$(MAKE) -C tests/onchip
	$(MAKE) -C tests/ddr3

$(OUTDIR)/crt0.o : common/crt0.s
	mkdir -p $(OUTDIR)
	$(GCC) -c common/crt0.s -o $(OUTDIR)/crt0.o
	
clean:
	rm -rf $(OUTDIR)