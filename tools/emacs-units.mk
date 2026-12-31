# Compile each configured translation unit through Lispect native blocks.
# Keep Clang's preprocessor and ABI layouts. A missing compiler, parse
# failure or changed instruction prevents publication of the object.
LP_UNITS := $(filter-out lispect-%.o,$(ALLOBJS))
LP_C := $(filter-out $(NS_OBJC_OBJ) alloc.o,$(LP_UNITS))
LP_OUT := ../../units
LP_INPUTS := lispect-unit native-unit.py lispect-units.mk

define lp_compile
	python3 native-unit.py ./lispect-unit $(LP_OUT)/$*.ll
	clang $(CFLAGS) -Xclang -llvm-verify-each -x ir -c $(LP_OUT)/$*.native.ll -o $@.tmp
	mv $@.tmp $@
endef

$(LP_C): %.o: %.c $(LP_INPUTS)
	$(CC) $(CPPFLAGS) $(ALL_CFLAGS) $(PROFILING_CFLAGS) -g0 -fno-discard-value-names -S -emit-llvm -o $(LP_OUT)/$*.ll $<
	$(lp_compile)

$(NS_OBJC_OBJ): %.o: %.m $(LP_INPUTS)
	$(CC) $(CPPFLAGS) $(ALL_OBJC_CFLAGS) $(PROFILING_CFLAGS) -g0 -fno-discard-value-names -S -emit-llvm -o $(LP_OUT)/$*.ll $<
	$(lp_compile)

.PHONY: lispect-manifest
lispect-manifest: $(LP_UNITS)
	@cat $(addprefix $(LP_OUT)/,$(LP_UNITS:.o=.tsv)) > $(LP_OUT)/manifest.tsv.tmp
	@mv $(LP_OUT)/manifest.tsv.tmp $(LP_OUT)/manifest.tsv
	@printf '%s\n' $(LP_UNITS) > $(LP_OUT)/objects.txt

# The map records which symbols survived optimization and dead stripping.
temacs$(EXEEXT): TEMACS_LDFLAGS += -Wl,-map,$(LP_OUT)/temacs.map
