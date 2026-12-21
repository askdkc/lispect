.PHONY: bootstrap selfhost test test-hosted
OUT ?= target/selfhost
HOST ?= $(OUT)/lispect
SOURCE = compiler/lispect.lisp
export LISPECT_RUNTIME_DIR := $(CURDIR)/compiler

# The frozen C translation is needed only when no Lispect compiler exists.
bootstrap: check-kernel
	mkdir -p $(OUT)
	clang -std=c11 -O1 -Icompiler bootstrap/seed.c -o $(OUT)/seed
	$(MAKE) selfhost HOST=$(OUT)/seed

selfhost: check-kernel
	mkdir -p $(OUT)
	$(HOST) build $(SOURCE) -o $(OUT)/next
	$(OUT)/next emit-c $(SOURCE) > $(OUT)/next.c
	$(OUT)/next build $(SOURCE) -o $(OUT)/rebuilt
	$(OUT)/rebuilt emit-c $(SOURCE) > $(OUT)/rebuilt.c
	cmp $(OUT)/next.c $(OUT)/rebuilt.c
	$(OUT)/rebuilt build examples/closures.lisp -o $(OUT)/closures
	test "$$($(OUT)/closures)" = 42
	$(OUT)/rebuilt run examples/collector.lisp
	mv $(OUT)/rebuilt $(OUT)/lispect

test-hosted:
	$(OUT)/lispect verify examples/higher-order.lisp
	$(OUT)/lispect build --verified examples/higher-order.lisp -o $(OUT)/higher-order
	test "$$($(OUT)/higher-order)" = 42
	$(OUT)/lispect build --verified --jobs 4 bench/mix.lisp -o $(OUT)/mix
	test "$$($(OUT)/mix 10000000)" = 21474829453926644
	$(OUT)/lispect emit-c --jobs 4 bench/mix.lisp | grep -q 'dispatch(reduce'
	! $(OUT)/lispect verify examples/rejected/callback.lisp 2>$(OUT)/failure.log
	grep -q E_PROOF $(OUT)/failure.log

# Link the compiler definitions into the suite for reader and editor tests.
# The last line is the CLI's (main) invocation.
TEST_SOURCES = tests/harness.lisp tests/repl.lisp tests/proofs.lisp tests/cli.lisp tests/tail.lisp \
               tests/translation.lisp tests/backends.lisp tests/suite.lisp
ifeq ($(shell uname -s)-$(shell uname -m),Darwin-arm64)
test: arm64
TEST_HOST = $(ARM_OUT)/lispect
else
test: bootstrap
TEST_HOST = $(OUT)/lispect
endif

define run_suite
	@set -eu; dir=$$(mktemp -d "$(abspath $(OUT))/tests.XXXXXXXX"); \
	trap 'rm -rf "$$dir"' EXIT; \
	sed '$$d' $(SOURCE) > "$$dir/suite.lisp"; \
	cat $(1) >> "$$dir/suite.lisp"; \
	"$(2)" build "$$dir/suite.lisp" -o "$$dir/test"; \
	"$$dir/test" "$(abspath $(2))" "$$dir"
endef

test: check-kernel
	$(call run_suite,$(TEST_SOURCES),$(TEST_HOST))

# Keep the candidate separate until both translations and all local theorems pass.
.PHONY: self-verify
self-verify: check-kernel
	mkdir -p $(OUT)/proof
	clang -std=c11 -O1 -Icompiler bootstrap/seed.c -o $(OUT)/proof/seed
	$(OUT)/proof/seed build proof/translation.lisp -o $(OUT)/proof/validate
	$(OUT)/proof/seed emit-c $(SOURCE) > $(OUT)/proof/compiler.c
	$(OUT)/proof/validate $(SOURCE) $(OUT)/proof/compiler.c
	clang -std=c11 -O3 -march=native -Icompiler $(OUT)/proof/compiler.c -o $(OUT)/proof/candidate
	$(OUT)/proof/candidate emit-c $(SOURCE) > $(OUT)/proof/replay.c
	$(OUT)/proof/validate $(SOURCE) $(OUT)/proof/replay.c
	cmp $(OUT)/proof/compiler.c $(OUT)/proof/replay.c
	$(OUT)/proof/validate project $(SOURCE) proof/domains.sexp > $(OUT)/proof/helpers.lisp
	cat proof/laws.lisp >> $(OUT)/proof/helpers.lisp
	$(OUT)/proof/candidate --json verify $(OUT)/proof/helpers.lisp
	$(OUT)/proof/candidate verify examples/graphs.lisp
	$(OUT)/proof/candidate verify examples/while.lisp
	$(OUT)/proof/candidate verify examples/compiler-io.lisp
	$(OUT)/proof/candidate run proof/semantics.lisp compiler/lispect.h
	$(OUT)/proof/candidate emit-c --no-interval --jobs 4 bench/solid/volume.lisp > $(OUT)/proof/solid.c
	$(OUT)/proof/validate bench/solid/volume.lisp $(OUT)/proof/solid.c 4
	$(OUT)/proof/candidate verify bench/solid/voxel.lisp
	$(OUT)/proof/candidate verify bench/solid/column.lisp
	$(OUT)/proof/candidate verify examples/transform.metal.lisp
	$(OUT)/proof/candidate run proof/metal.lisp
	$(OUT)/proof/candidate optimize bench/solid/volume.lisp > $(OUT)/proof/specialized.lisp
	$(OUT)/proof/candidate emit-proof bench/solid/volume.lisp > $(OUT)/proof/interval.smt2
	$(OUT)/proof/candidate emit-kernel bench/solid/volume.lisp > $(OUT)/proof/automatic.lisp
	$(OUT)/proof/candidate verify $(OUT)/proof/automatic.lisp
	clang -std=c11 -O3 -march=native -Icompiler proof/root-check.c -o $(OUT)/proof/root-check
	$(OUT)/proof/root-check
	mv $(OUT)/proof/candidate $(OUT)/lispect

# The embedded validator is kept in the source so one source file can still
# rebuild the compiler in an otherwise empty working directory.
.PHONY: check-kernel sync-kernel
check-kernel: check-metal-source check-interval-source
	mkdir -p $(OUT)/proof
	sed -n '1,/^; END TRANSLATION KERNEL/p' proof/translation.lisp > $(OUT)/proof/standalone.lisp
	sed -n '/^; BEGIN TRANSLATION KERNEL/,/^; END TRANSLATION KERNEL/p' $(SOURCE) | sed '1d' > $(OUT)/proof/embedded.lisp
	cmp $(OUT)/proof/standalone.lisp $(OUT)/proof/embedded.lisp

sync-kernel:
	mkdir -p $(OUT)/proof
	sed -n '1,/^; BEGIN TRANSLATION KERNEL/p' $(SOURCE) > $(OUT)/proof/source.lisp
	sed -n '1,/^; END TRANSLATION KERNEL/p' proof/translation.lisp >> $(OUT)/proof/source.lisp
	sed '1,/^; END TRANSLATION KERNEL/d' $(SOURCE) >> $(OUT)/proof/source.lisp
	cp $(OUT)/proof/source.lisp $(SOURCE)

.PHONY: stress-gc
stress-gc:
	mkdir -p $(OUT)/proof
	$(OUT)/lispect emit-c proof/gc-stress.lisp > $(OUT)/proof/collect.c
	clang -std=c11 -O1 -Icompiler -DLISPECT_GC_STRESS -fsanitize=address,undefined -fno-sanitize-recover=all $(OUT)/proof/collect.c -o $(OUT)/proof/collect
	$(OUT)/proof/collect

.PHONY: sync-metal check-metal-source benchmark-metal
sync-metal:
	mkdir -p $(OUT)/proof
	sed -n '1,/^; BEGIN METAL BACKEND/p' $(SOURCE) > $(OUT)/proof/with-metal.lisp
	cat compiler/metal.lisp >> $(OUT)/proof/with-metal.lisp
	sed -n '/^; END METAL BACKEND/,$$p' $(SOURCE) >> $(OUT)/proof/with-metal.lisp
	cp $(OUT)/proof/with-metal.lisp $(SOURCE)

check-metal-source:
	mkdir -p $(OUT)/proof
	sed -n '/^; BEGIN METAL BACKEND/,/^; END METAL BACKEND/p' $(SOURCE) | sed '1d;$$d' > $(OUT)/proof/metal.lisp
	cmp compiler/metal.lisp $(OUT)/proof/metal.lisp

benchmark-metal:
	LISPECT=$(OUT)/lispect bench/solid/build.sh
	target/solid/benchmark bench/solid/volume.metal bench/solid/column.metal --batch

.PHONY: sync-interval check-interval-source
sync-interval:
	mkdir -p $(OUT)/proof
	sed -n '1,/^; BEGIN INTERVAL PASS/p' $(SOURCE) > $(OUT)/proof/with-interval.lisp
	cat compiler/interval.lisp >> $(OUT)/proof/with-interval.lisp
	sed -n '/^; END INTERVAL PASS/,$$p' $(SOURCE) >> $(OUT)/proof/with-interval.lisp
	cp $(OUT)/proof/with-interval.lisp $(SOURCE)

check-interval-source:
	mkdir -p $(OUT)/proof
	sed -n '/^; BEGIN INTERVAL PASS/,/^; END INTERVAL PASS/p' $(SOURCE) | sed '1d;$$d' > $(OUT)/proof/interval.lisp
	cmp compiler/interval.lisp $(OUT)/proof/interval.lisp

.PHONY: check-arm64-source sync-arm64
check-kernel: check-arm64-source check-packed-source
.PHONY: check-packed-source sync-packed
check-packed-source:
	mkdir -p $(OUT)/proof
	sed -n '/^; BEGIN PACKED FRONTEND/,/^; END PACKED FRONTEND/p' $(SOURCE) | sed '1d;$$d' > $(OUT)/proof/packed.lisp
	cmp compiler/packed.lisp $(OUT)/proof/packed.lisp

sync-packed:
	mkdir -p $(OUT)/proof
	sed -n '1,/^; BEGIN PACKED FRONTEND/p' $(SOURCE) > $(OUT)/proof/with-packed.lisp
	cat compiler/packed.lisp >> $(OUT)/proof/with-packed.lisp
	sed -n '/^; END PACKED FRONTEND/,$$p' $(SOURCE) >> $(OUT)/proof/with-packed.lisp
	cp $(OUT)/proof/with-packed.lisp $(SOURCE)

check-arm64-source:
	mkdir -p $(OUT)/proof
	sed -n '/^; BEGIN ARM64 BACKEND/,/^; END ARM64 BACKEND/p' $(SOURCE) | sed '1d;$$d' > $(OUT)/proof/arm64.lisp
	cmp compiler/arm64.lisp $(OUT)/proof/arm64.lisp

sync-arm64:
	mkdir -p $(OUT)/proof
	sed -n '1,/^; BEGIN ARM64 BACKEND/p' $(SOURCE) > $(OUT)/proof/with-arm64.lisp
	cat compiler/arm64.lisp >> $(OUT)/proof/with-arm64.lisp
	sed -n '/^; END ARM64 BACKEND/,$$p' $(SOURCE) >> $(OUT)/proof/with-arm64.lisp
	cp $(OUT)/proof/with-arm64.lisp $(SOURCE)

# Only the initial seed and a change to the native runtime need Clang.
# Once the image exists, selfhost-arm64 requires the native compiler alone.
ARM_OUT ?= target/arm64
ARM_HOST ?= $(ARM_OUT)/lispect
.PHONY: arm64 bootstrap-arm64 selfhost-arm64 test-arm64
arm64: $(ARM_OUT)/lispect

ARM_RUNTIME = compiler/arm64-host.c compiler/arm64-image.h compiler/arm64-packed.h compiler/lispect.h
$(ARM_OUT)/lispect: $(SOURCE) compiler/arm64.lisp compiler/packed.lisp $(ARM_RUNTIME)
	@if test -x $@ && test -z "$(filter $(ARM_RUNTIME),$?)"; then \
	    $(MAKE) selfhost-arm64; else $(MAKE) bootstrap-arm64; fi

ifeq ($(shell uname -s)-$(shell uname -m),Darwin-arm64)
bootstrap self-verify: $(OUT)/arm64-runtime
endif

$(OUT)/arm64-runtime: $(ARM_RUNTIME)
	mkdir -p $(OUT)
	clang -std=c11 -O3 -mmacosx-version-min=13.0 compiler/arm64-host.c -o $@

bootstrap-arm64: check-kernel $(OUT)/arm64-runtime
	mkdir -p $(ARM_OUT) $(OUT)
	clang -std=c11 -O1 -Icompiler bootstrap/seed.c -o $(ARM_OUT)/seed
	LISPECT_ARM64_RUNTIME=$(abspath $(OUT))/arm64-runtime $(ARM_OUT)/seed build --arm64 $(SOURCE) -o $(ARM_OUT)/first
	$(MAKE) selfhost-arm64 ARM_HOST=$(ARM_OUT)/first

selfhost-arm64: check-kernel
	mkdir -p $(ARM_OUT)
	PATH=/nonexistent $(ARM_HOST) build --arm64 $(SOURCE) -o $(ARM_OUT)/next
	PATH=/nonexistent $(ARM_OUT)/next build --arm64 $(SOURCE) -o $(ARM_OUT)/rebuilt
	cmp $(ARM_OUT)/next $(ARM_OUT)/rebuilt
	PATH=/nonexistent $(ARM_OUT)/rebuilt build --arm64 examples/closures.lisp -o $(ARM_OUT)/closures
	test "$$($(ARM_OUT)/closures)" = 42
	PATH=/nonexistent $(ARM_OUT)/rebuilt run --arm64 examples/collector.lisp
	mv $(ARM_OUT)/rebuilt $(ARM_OUT)/lispect

test-arm64: arm64 check-kernel
	$(call run_suite,tests/harness.lisp tests/arm64.lisp,$(ARM_OUT)/lispect)

.PHONY: mlx
mlx: check-kernel target/mlx/lispect
target/mlx/lispect: compiler/lispect.lisp compiler/lispect.h bootstrap/seed.c
	mkdir -p target/mlx
	clang -std=c11 -O1 -Icompiler bootstrap/seed.c -o target/mlx/seed
	target/mlx/seed build compiler/lispect.lisp -o $@

.PHONY: check-repl-source sync-repl
check-kernel: check-repl-source
check-repl-source:
	mkdir -p $(OUT)/proof
	sed -n '/^; BEGIN REPL$$/,/^; END REPL$$/p' $(SOURCE) | sed '1d;$$d' > $(OUT)/proof/repl.lisp
	cmp compiler/repl.lisp $(OUT)/proof/repl.lisp

sync-repl:
	mkdir -p $(OUT)/proof
	sed -n '1,/^; BEGIN REPL$$/p' $(SOURCE) > $(OUT)/proof/with-repl.lisp
	cat compiler/repl.lisp >> $(OUT)/proof/with-repl.lisp
	sed -n '/^; END REPL$$/,$$p' $(SOURCE) >> $(OUT)/proof/with-repl.lisp
	cp $(OUT)/proof/with-repl.lisp $(SOURCE)
