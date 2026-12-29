# Included by the candidate's generated src/Makefile, after configuration.
# Clang supplies target-specific layouts and host operations. Keep the IR
# unoptimized until Lispect's continuation edges have replaced the markers.
alloc.o: alloc.c $(LP_INPUTS) lispect-mark.ll emacs-mark.ll emacs-flow.py lispect-alloc.mk
	$(CC) $(CPPFLAGS) $(ALL_CFLAGS) $(PROFILING_CFLAGS) -g0 -S -emit-llvm \
	  -Xclang -disable-llvm-passes -Xclang -disable-lifetime-markers \
	  -fno-discard-value-names alloc.c -o lispect-host.ll
	python3 emacs-flow.py lispect-host.ll lispect-mark.ll emacs-mark.ll > lispect-heap.ll
	clang $(filter-out -flto%,$(CFLAGS)) -O3 -Xclang -llvm-verify-each -x ir -S -emit-llvm lispect-heap.ll -o $(LP_OUT)/alloc.ll
	python3 emacs-unit.py ./lispect-unit $(LP_OUT)/alloc.ll
	clang $(CFLAGS) -O3 -Xclang -llvm-verify-each -x ir -c $(LP_OUT)/alloc.native.ll -o $@.tmp
	mv $@.tmp $@
