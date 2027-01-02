.PHONY: bootstrap selfhost test test-hosted
OUT ?= target/selfhost
HOST ?= $(OUT)/lispect
SOURCE = compiler/lispect.lisp
export LISPECT_RUNTIME_DIR := $(CURDIR)/compiler

ARM_OUT ?= target/arm64
ARM_HOST ?= $(ARM_OUT)/lispect
BOOT_HOST ?=
NATIVE_INPUTS = bootstrap/build.lisp bootstrap/native.lisp $(wildcard runtime/*.lisp) \
                $(DIALECT_INPUTS) \
                $(SOURCE) compiler/arm64.lisp compiler/arm64-opt.lisp compiler/packed.lisp
APPLE_ARM64 := $(filter Darwin-arm64,$(shell uname -s)-$(shell uname -m))

ifneq ($(APPLE_ARM64),)
bootstrap: bootstrap-arm64
	mkdir -p $(OUT)
	cp $(ARM_OUT)/lispect $(OUT)/lispect

selfhost: check-kernel
	$(MAKE) selfhost-arm64 ARM_OUT=$(OUT) ARM_HOST="$(HOST)"
else
# Other platforms require an installed compatible Lispect compiler.
bootstrap: selfhost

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

endif

.PHONY: linux-x86_64
linux-x86_64: target/x86_64/lispect

WIN_OUT = target/windows
WIN_HEADERS = compiler/lispect.h compiler/lispect-windows.h compiler/lispect-win-argv.h
WIN_LOCAL_HEADERS = $(patsubst compiler/%,$(WIN_OUT)/%,$(WIN_HEADERS))
WIN_CC = zig cc -target x86_64-windows-gnu -municode -s
ROSETTA_INPUTS = compiler/rosetta-vm.h compiler/rosetta.h compiler/lispect.h \
                 $(WIN_OUT)/driver.c $(WIN_OUT)/rosetta-dispatch.inc
ROSETTA_FLAGS = -std=c11 -O2 -Icompiler -I$(WIN_OUT) -include compiler/rosetta-vm.h
ROSETTA_HOST = $(if $(APPLE_ARM64),$(ARM_OUT)/lispect,target/x86_64/lispect)

.PHONY: windows-x86_64 test-rosetta-windows
windows-x86_64: $(WIN_OUT)/Rosetta.exe $(WIN_OUT)/lispect.exe

$(WIN_OUT)/compiler.c: $(SOURCE) $(ROSETTA_HOST)
	mkdir -p $(@D)
	$(ROSETTA_HOST) emit-c $< > $@.tmp && mv $@.tmp $@

$(WIN_OUT)/%.h: compiler/%.h
	mkdir -p $(@D)
	cp $< $@

$(WIN_OUT)/lispect.exe: $(WIN_OUT)/compiler.c $(WIN_LOCAL_HEADERS) Makefile
	$(WIN_CC) -std=c11 -O2 -Icompiler $< -o $@

$(WIN_OUT)/driver.c: compiler/rosetta.lisp $(ROSETTA_HOST)
	mkdir -p $(@D)
	$(ROSETTA_HOST) emit-c $< > $@.tmp && mv $@.tmp $@

$(WIN_OUT)/rosetta-dispatch.inc: tools/rosetta-dispatch.py tools/rosetta.py
	mkdir -p $(@D)
	python3 $< > $@.tmp && mv $@.tmp $@

$(WIN_OUT)/Rosetta.exe: $(ROSETTA_INPUTS) $(WIN_HEADERS) Makefile
	$(WIN_CC) $(ROSETTA_FLAGS) $(WIN_OUT)/driver.c -o $@

$(WIN_OUT)/runner: $(ROSETTA_INPUTS) Makefile
	$(CC) $(ROSETTA_FLAGS) $(WIN_OUT)/driver.c -lm -o $@

test-rosetta-windows: windows-x86_64 $(WIN_OUT)/runner
	$(CC) -std=c11 -Wall -Wextra -Werror -Icompiler tests/windows-argv.c -o $(WIN_OUT)/test-argv
	$(WIN_OUT)/test-argv
	$(ARM_OUT)/lispect build tests/windows-process.lisp -o $(WIN_OUT)/host-process.arm64
	$(WIN_OUT)/runner $(WIN_OUT)/host-process.arm64
	$(WIN_OUT)/runner $(WIN_OUT)/host-process.arm64 solver
	python3 tests/rosetta.py windows

$(WIN_OUT)/runner-linux: $(ROSETTA_INPUTS) Makefile
	zig cc -target x86_64-linux-musl -static $(ROSETTA_FLAGS) $(WIN_OUT)/driver.c -lm -o $@

.PHONY: windows-kit test-rosetta-vm
test-rosetta-vm: $(WIN_OUT)/runner-linux
	python3 tests/rosetta.py vm-blink

windows-kit: windows-x86_64 $(ARM_OUT)/lispect
	$(ARM_OUT)/lispect build examples/closures.lisp -o $(WIN_OUT)/closures.arm64
	$(ARM_OUT)/lispect build examples/script.lisp -o $(WIN_OUT)/script.arm64
	$(ARM_OUT)/lispect build bench/mix.lisp -o $(WIN_OUT)/mix.arm64
	$(ARM_OUT)/lispect build tests/windows-process.lisp -o $(WIN_OUT)/process.arm64
	python3 tools/rosetta.py $(WIN_OUT)/closures.arm64 --target windows -o $(WIN_OUT)/closures.exe
	python3 tools/rosetta.py $(WIN_OUT)/process.arm64 --target windows -o $(WIN_OUT)/process.exe
	python3 -m zipfile -c $(WIN_OUT)/Lispect-Windows-x86_64.zip $(WIN_OUT)/Rosetta.exe \
	  $(WIN_OUT)/lispect.exe $(WIN_HEADERS) $(WIN_OUT)/process.arm64 $(WIN_OUT)/process.exe \
	  examples/closures.lisp examples/script.lisp examples/verified.lisp examples/rejected/overflow.lisp \
	  tests/windows-process.lisp $(SOURCE) \
	  $(WIN_OUT)/closures.exe $(WIN_OUT)/closures.arm64 $(WIN_OUT)/script.arm64 \
	  $(WIN_OUT)/mix.arm64 tests/rosetta-windows.ps1 docs/windows.md LICENSE

target/x86_64/lispect: tools/bootstrap-hosted.py tools/rosetta.py compiler/rosetta.h \
                        compiler/lispect.h $(SOURCE) bootstrap/lispect-arm64.gz bootstrap/lispect-arm64.sha256
	python3 tools/bootstrap-hosted.py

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
TEST_SOURCES = tests/harness.lisp tests/repl.lisp tests/proofs.lisp tests/cli.lisp tests/dialects.lisp tests/tail.lisp \
               tests/translation.lisp tests/validation.lisp tests/reasoning.lisp tests/backends.lisp tests/suite.lisp
ifneq ($(APPLE_ARM64),)
test: arm64 test-emacs-tools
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
	"$$dir/test" "$(abspath $(2))" "$$dir" $(3)
endef

test: check-kernel
	$(call run_suite,$(TEST_SOURCES),$(TEST_HOST))

# Keep the candidate separate until both translations and all local theorems pass.
.PHONY: self-verify
self-verify: check-kernel $(if $(APPLE_ARM64),arm64,bootstrap)
	mkdir -p $(OUT)/proof
	cp $(TEST_HOST) $(OUT)/proof/seed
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
	cp $(if $(APPLE_ARM64),$(TEST_HOST),$(OUT)/proof/candidate) $(OUT)/lispect

# The embedded validator is kept in the source so one source file can still
# rebuild the compiler in an otherwise empty working directory.
.PHONY: check-kernel sync-kernel
check-kernel: check-metal-source check-interval-source check-dialects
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
stress-gc: $(if $(APPLE_ARM64),stress-gc-arm64)
	mkdir -p $(OUT)/proof
	$(TEST_HOST) emit-c proof/gc-stress.lisp > $(OUT)/proof/collect.c
	clang -std=c11 -O1 -Icompiler -DLISPECT_GC_STRESS -fsanitize=address,undefined -fno-sanitize-recover=all $(OUT)/proof/collect.c -o $(OUT)/proof/collect
	$(OUT)/proof/collect

# Keep the dialect runtime as readable Lispect, embedded as a string so
# self-hosted compilers can translate files without a source checkout.
.PHONY: sync-dialects check-dialects
DIALECT_COMPILER = compiler/dialects.lisp compiler/dialect-types.lisp compiler/dialect-expand.lisp compiler/dialect-calls.lisp compiler/dialect-objects.lisp compiler/dialect-control.lisp
DIALECT_RUNTIME = compiler/dialect-runtime.lisp compiler/dialect-common.lisp compiler/dialect-numbers.lisp
DIALECT_INPUTS = $(DIALECT_COMPILER) $(DIALECT_RUNTIME)
$(OUT)/proof/dialects.lisp: $(DIALECT_INPUTS) Makefile
	mkdir -p $(OUT)/proof
	cat $(DIALECT_COMPILER) > $@
	echo '(defun dialect-runtime () str "' >> $@
	sed 's/\\/\\\\/g;s/"/\\"/g' $(DIALECT_RUNTIME) >> $@
	echo '")' >> $@

sync-dialects: $(OUT)/proof/dialects.lisp
	sed -n '1,/^; BEGIN DIALECTS/p' $(SOURCE) > $(OUT)/proof/with-dialects.lisp
	cat $< >> $(OUT)/proof/with-dialects.lisp
	sed -n '/^; END DIALECTS/,$$p' $(SOURCE) >> $(OUT)/proof/with-dialects.lisp
	cp $(OUT)/proof/with-dialects.lisp $(SOURCE)

check-dialects: $(OUT)/proof/dialects.lisp
	sed -n '/^; BEGIN DIALECTS/,/^; END DIALECTS/p' $(SOURCE) | sed '1d;$$d' > $(OUT)/proof/embedded-dialects.lisp
	cmp $< $(OUT)/proof/embedded-dialects.lisp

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
check-kernel: check-arm64-source check-arm64-opt check-packed-source
.PHONY: check-arm64-opt sync-arm64-opt
check-arm64-opt:
	mkdir -p $(OUT)/proof
	sed -n '/^; BEGIN ARM64 OPTIMIZER/,/^; END ARM64 OPTIMIZER/p' $(SOURCE) | sed '1d;$$d' > $(OUT)/proof/arm64-opt.lisp
	cmp compiler/arm64-opt.lisp $(OUT)/proof/arm64-opt.lisp

sync-arm64-opt:
	mkdir -p $(OUT)/proof
	sed -n '1,/^; BEGIN ARM64 OPTIMIZER/p' $(SOURCE) > $(OUT)/proof/with-arm64-opt.lisp
	cat compiler/arm64-opt.lisp >> $(OUT)/proof/with-arm64-opt.lisp
	sed -n '/^; END ARM64 OPTIMIZER/,$$p' $(SOURCE) >> $(OUT)/proof/with-arm64-opt.lisp
	cp $(OUT)/proof/with-arm64-opt.lisp $(SOURCE)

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

# A previous native Lispect compiles the bootstrap driver. The driver
# rebuilds the runtime from source, then compiles the program region.
.PHONY: arm64 bootstrap-arm64 selfhost-arm64 test-arm64 stress-gc-arm64
arm64: $(ARM_OUT)/lispect

ifdef LISPECT_PREBUILT
$(ARM_OUT)/lispect: $(LISPECT_PREBUILT)
	mkdir -p $(ARM_OUT)
	ln -sf "$(abspath $<)" "$@"
else
$(ARM_OUT)/lispect: $(NATIVE_INPUTS) Makefile
	$(MAKE) bootstrap-arm64
endif

# bootstrap/build.lisp compares both runtime shells and both compiler
# images, then checks the signature of b/first. The private Emacs build
# can use that image directly. Full standalone bootstrap also tests the CLI
# fixed point via selfhost-arm64.
.PHONY: check-emacs-kernel
check-emacs-kernel:
	python3 -B tools/emacs-kernel.py "$(SOURCE)"

bootstrap-arm64: $(if $(filter 1,$(EMACS_TOOL_BOOTSTRAP)),check-emacs-kernel,check-kernel)
	mkdir -p $(ARM_OUT)
	@set -eu; dir=$$(mktemp -d "$(abspath $(ARM_OUT))/bootstrap.XXXXXXXX"); \
	trap 'rm -rf "$$dir"' EXIT; \
	host="$(BOOT_HOST)"; \
	if test -z "$$host"; then \
	  shasum -a 256 -c bootstrap/lispect-arm64.sha256; \
	  gzip -dc bootstrap/lispect-arm64.gz > "$$dir/seed"; \
	  chmod 700 "$$dir/seed"; codesign --verify --strict "$$dir/seed"; host="$$dir/seed"; \
	fi; \
	"$$host" build --arm64 bootstrap/build.lisp -o "$$dir/bootstrap"; \
	"$$dir/bootstrap" "$$host" "$$dir"; \
	if test "$(EMACS_TOOL_BOOTSTRAP)" = 1; then \
	  PATH=/nonexistent "$$dir/b/first" build --arm64 examples/closures.lisp -o "$$dir/closures"; \
	  test "$$("$$dir/closures")" = 42; \
	  PATH=/nonexistent "$$dir/b/first" run --arm64 examples/collector.lisp; \
	  mv "$$dir/b/first" "$(ARM_OUT)/lispect"; \
	else \
	  $(MAKE) selfhost-arm64 ARM_HOST="$$dir/b/first"; \
	fi

selfhost-arm64: check-kernel
	mkdir -p $(ARM_OUT)
	PATH=/nonexistent "$(ARM_HOST)" build --arm64 $(SOURCE) -o $(ARM_OUT)/next
	PATH=/nonexistent $(ARM_OUT)/next build --arm64 $(SOURCE) -o $(ARM_OUT)/rebuilt
	cmp $(ARM_OUT)/next $(ARM_OUT)/rebuilt
	PATH=/nonexistent $(ARM_OUT)/rebuilt build --arm64 examples/closures.lisp -o $(ARM_OUT)/closures
	test "$$($(ARM_OUT)/closures)" = 42
	PATH=/nonexistent $(ARM_OUT)/rebuilt run --arm64 examples/collector.lisp
	mv $(ARM_OUT)/rebuilt $(ARM_OUT)/lispect

# Exercise a fresh checkout containing only the native build inputs.
.PHONY: test-bootstrap
test-bootstrap: arm64
	@set -eu; dir=$$(mktemp -d "$(abspath $(ARM_OUT))/clean.XXXXXXXX"); \
	trap 'rm -rf "$$dir"' EXIT; \
	mkdir "$$dir/compiler" "$$dir/bootstrap" "$$dir/runtime" "$$dir/proof" "$$dir/examples"; \
	cp Makefile "$$dir/"; cp compiler/*.lisp "$$dir/compiler/"; \
	cp bootstrap/*.lisp bootstrap/lispect-arm64.* "$$dir/bootstrap/"; cp runtime/*.lisp "$$dir/runtime/"; \
	cp proof/translation.lisp "$$dir/proof/"; cp examples/closures.lisp examples/collector.lisp "$$dir/examples/"; \
	$(MAKE) -C "$$dir" bootstrap OUT=target/selfhost ARM_OUT=target/arm64 BOOT_HOST=; \
	cmp $(ARM_OUT)/lispect "$$dir/target/arm64/lispect"

# The kit must be able to rebuild the whole runtime without this Makefile.
.PHONY: native-kit
native-kit: arm64
	@set -eu; dir=$$(mktemp -d "$(abspath $(ARM_OUT))/kit.XXXXXXXX"); \
	trap 'rm -rf "$$dir"' EXIT; \
	kit="$$dir/lispect-native"; mkdir -p "$$kit/compiler" "$$kit/bootstrap" "$$kit/runtime" "$$dir/work"; \
	cp $(ARM_OUT)/lispect LICENSE bootstrap/README.md "$$kit/"; \
	cp $(SOURCE) "$$kit/compiler/"; cp bootstrap/*.lisp "$$kit/bootstrap/"; cp runtime/*.lisp "$$kit/runtime/"; \
	(cd "$$kit" && ./lispect run bootstrap/build.lisp ./lispect "$$dir/work"); \
	cmp "$$kit/lispect" "$$dir/work/b/first"; \
	COPYFILE_DISABLE=1 tar -C "$$dir" -czf "$$dir/kit.tar.gz" lispect-native; \
	mv "$$dir/kit.tar.gz" $(ARM_OUT)/lispect-native.tar.gz

.PHONY: test-php
test-php: $(ARM_OUT)/lispect
	python3 -B tests/php-compile.py "$(ARM_OUT)/lispect"

.PHONY: test-go
test-go: $(ARM_OUT)/lispect
	python3 -B tests/go-compile.py "$(ARM_OUT)/lispect"

.PHONY: test-swift test-apple test-ir-rewrite test-native-ir test-c-family
test-c-family: $(ARM_OUT)/lispect-unit
	python3 -B tests/c-family.py "$(ARM_OUT)/lispect"
	python3 -B tests/c-closed.py "$(ARM_OUT)/lispect" "$(ARM_OUT)/lispect-unit"
	python3 -B tests/c-loop-contracts.py "$(ARM_OUT)/lispect-unit"
	python3 -B tests/native-frontend.py "$(ARM_OUT)/lispect"
	python3 -B tests/native-byte-reductions.py "$(ARM_OUT)/lispect"

test-native-ir: test-ir-rewrite
	python3 -B tests/shared-arm64.py "$(ARM_OUT)/lispect"
	python3 -B tests/optimizer-series.py "$(ARM_OUT)/lispect" "$(ARM_OUT)/lispect-unit"
	python3 -B tests/optimizer-copy.py "$(ARM_OUT)/lispect-unit"
	python3 -B tests/native-ir.py "$(ARM_OUT)/lispect"
	python3 -B tests/native-llvm.py "$(ARM_OUT)/lispect"
	python3 -B tests/native-neon.py "$(ARM_OUT)/lispect-unit"
	python3 -B tests/native-unwind.py "$(ARM_OUT)/lispect-unit"
	python3 -B tests/native-wide.py "$(ARM_OUT)/lispect-unit"
	python3 -B tests/native-conditional.py "$(ARM_OUT)/lispect-unit"
	python3 -B tests/cpython-abi.py "$(ARM_OUT)/lispect-unit"

# Replay a saved, checked 181-unit IR corpus without a host code generator.
.PHONY: test-emacs-direct-ir
test-emacs-direct-ir: $(ARM_OUT)/lispect
	@test -f "$(EMACS_IR)/verified.json" && test -n "$(EMACS_IR_OUT)"
	python3 -B tests/native-emacs-direct.py "$(EMACS_IR)" "$(EMACS_IR_OUT)" --host "$(ARM_OUT)/lispect" -j "$(EMACS_JOBS)"
	python3 -B tests/emacs-ssa-values.py "$(EMACS_IR_OUT)/object" "$(EMACS_IR_OUT)/link"

# Optional reference import from original C for the earlier comparison build.
.PHONY: test-emacs-upstream-ir
test-emacs-upstream-ir:
	@test -n "$(EMACS_BUILD)" && test -f "$(EMACS_BUILD)/emacs-build.json"
	@test -n "$(EMACS_IR_OUT)"
	python3 -B tests/native-emacs-tree.py "$(EMACS_BUILD)" "$(EMACS_IR_OUT)" -j "$(EMACS_JOBS)"

test-ir-rewrite: $(ARM_OUT)/lispect-unit
	python3 -B tests/ir-rewrite.py "$(ARM_OUT)/lispect"

test-swift: $(ARM_OUT)/lispect-unit
	python3 -B tests/swift-compile.py "$(ARM_OUT)/lispect"

test-apple: test-swift
	python3 -B tests/apple-compile.py "$(ARM_OUT)/lispect"
	python3 -B tests/closed-ownership.py "$(ARM_OUT)/lispect" "$(ARM_OUT)/lispect-unit"

test-arm64: arm64 check-kernel test-emacs-tools test-apple test-native-ir test-c-family
	python3 -B tests/optimizer-axis.py "$(ARM_OUT)/lispect"
	python3 -B tests/optimizer-bytes.py "$(ARM_OUT)/lispect"
	$(call run_suite,tests/harness.lisp tests/arm64.lisp,$(ARM_OUT)/lispect)

stress-gc-arm64: arm64
	$(ARM_OUT)/lispect build proof/gc-stress.lisp -o $(ARM_OUT)/gc-stress
	LISPECT_GC_STRESS=1 $(ARM_OUT)/gc-stress

# A separate, opt-in C accelerator for comparison with the native build.
.PHONY: packed test-packed
packed: arm64
	mkdir -p target/packed
	clang -std=c11 -O3 -Icompiler -mmacosx-version-min=13.0 optional/packed/arm64-host.c -o target/packed/runtime
	sed '$$d' $(SOURCE) > target/packed/driver.lisp
	cat bootstrap/native.lisp >> target/packed/driver.lisp
	$(ARM_OUT)/lispect build target/packed/driver.lisp -o target/packed/driver
	target/packed/driver words $(SOURCE) > target/packed/words
	@set -eu; dir=$$(mktemp -d target/packed/boot.XXXXXXXX); \
	trap 'rm -rf "$$dir"' EXIT; \
	target/packed/runtime target/packed/words "$$dir/host"; \
	mv "$$dir/host" target/packed/host
	$(MAKE) selfhost-arm64 ARM_OUT=target/packed ARM_HOST=target/packed/host

test-packed: packed
	$(call run_suite,tests/harness.lisp tests/arm64.lisp,target/packed/lispect,packed)

.PHONY: mlx
mlx: arm64
	mkdir -p target/mlx
	cp $(ARM_OUT)/lispect target/mlx/lispect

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

# Optional hosted compiler. Its executable reuses the Lispect reader utilities.
.PHONY: emacs-module
emacs-module: $(ARM_OUT)/lispect-emacs
$(ARM_OUT)/lispect-emacs: $(ARM_OUT)/lispect compiler/emacs-module.lisp compiler/emacs-native.lisp compiler/emacs-macho.lisp compiler/emacs-eln-arm64.lisp compiler/emacs-bytes.lisp emacs/preload.lisp bench/emacs/editor.lisp $(SOURCE)
	mkdir -p $(ARM_OUT)
	set -eo pipefail; { \
	  sed '$$d' $(SOURCE); \
	  cat compiler/emacs-bytes.lisp compiler/emacs-native.lisp compiler/emacs-macho.lisp compiler/emacs-eln-arm64.lisp emacs/preload.lisp bench/emacs/editor.lisp compiler/emacs-module.lisp; \
	} | $(ARM_OUT)/lispect build --arm64 - -o "$@.tmp"; mv -f "$@.tmp" "$@"

EMACS_INCLUDE ?= $(HOME)/Applications/Emacs.app/Contents/Resources/include
EMACS_OUT ?= target/emacs/tree
EMACS_JOBS ?= 6
EMACS_FORMAT ?= module
EMACS_INCREMENTAL ?= 1
.PHONY: emacs-tree
# Build every textual input, including test resources. Never load the tree.
emacs-tree: emacs-module
	@test -n "$(EMACS_SOURCE)" && test -d "$(EMACS_SOURCE)/lisp"
	@test "$(EMACS_FORMAT)" = eln || { test "$(EMACS_FORMAT)" = module && test -f "$(EMACS_INCLUDE)/emacs-module.h"; }
ifeq ($(EMACS_FORMAT),eln)
	python3 tools/emacs-tree.py "$(ARM_OUT)/lispect-emacs" "$(EMACS_TARGET)" "$(EMACS_SOURCE)" "$(EMACS_OUT)" "$(EMACS_JOBS)" "$(EMACS_INCREMENTAL)"
else
	@mkdir -p "$(EMACS_OUT)"
	@set -eu; export out="$(abspath $(EMACS_OUT))" tool="$(abspath $(ARM_OUT))/lispect-emacs" inc="$(EMACS_INCLUDE)"; \
	cd "$(EMACS_SOURCE)"; \
	find . -type f -name '*.el' -print0 | xargs -0 -P $(EMACS_JOBS) -n 8 sh -c '\
	  for file do \
	    dest="$$out/$${file%.el}"; mkdir -p "$${dest%/*}" || exit 1; \
	    if test "$$(head -c 4 "$$file")" = ";ELC"; then printf "BYTECODE\t%s\n" "$$file"; \
	    elif ! "$$tool" mixed "$$file" "$$dest.dylib" "$$inc" -O0 2>"$$dest.dylib.log"; then printf "FAILED\t%s\n" "$$file"; fi; \
	  done' sh > "$$out/unsorted.tsv"; \
	LC_ALL=C sort "$$out/unsorted.tsv" > "$$out/manifest.tsv"; \
	awk -F '\t' '$$1=="FAILED"{bad++;next} $$1=="BYTECODE"{skip++;next} {ok++; defs+=$$3; candidates+=$$4} END{printf "%d modules, %d errors, %d binary files, %d/%d direct defun candidates\n",ok,bad,skip,candidates,defs; exit bad!=0}' "$$out/manifest.tsv"
endif

.PHONY: test-emacs-module benchmark-emacs
test-emacs-module: emacs-module
	$(ARM_OUT)/lispect run tests/emacs-module.lisp $(ARM_OUT)/lispect-emacs $(ARM_OUT)/emacs-test.dylib "$(EMACS_INCLUDE)"

benchmark-emacs: emacs-module
	@test -n "$(EMACS_SOURCE)" && test -d "$(EMACS_SOURCE)/lisp"
	@mkdir -p target/emacs/timing
	$(ARM_OUT)/lispect run bench/emacs/compare.lisp "$(EMACS_SOURCE)" "$(CURDIR)/target/emacs/timing" "$(abspath $(ARM_OUT))/lispect-emacs" "$(EMACS_INCLUDE)" > target/emacs/results.tsv
	@cut -f1-3,5-6 target/emacs/results.tsv

.PHONY: test-emacs-native test-emacs-tree benchmark-emacs-native
test-emacs-tree: emacs-module
	python3 tests/emacs-tree.py "$(ARM_OUT)/lispect-emacs" "$(EMACS_TARGET)"

test-emacs-native: emacs-module
	$(ARM_OUT)/lispect run tests/emacs-native.lisp $(ARM_OUT)/lispect-emacs $(ARM_OUT)/emacs-native-test.eln

benchmark-emacs-native: emacs-module
	@test -n "$(EMACS_SOURCE)" && test -d "$(EMACS_SOURCE)/lisp"
	@mkdir -p target/emacs/eln-bench
	$(ARM_OUT)/lispect run bench/emacs/compare.lisp "$(EMACS_SOURCE)" "$(CURDIR)/target/emacs/eln-bench" "$(abspath $(ARM_OUT))/lispect-emacs" eln > target/emacs/eln-times.tsv
	@cut -f1-3,5-6 target/emacs/eln-times.tsv
	$(ARM_OUT)/lispect run bench/emacs/build.lisp "$(CURDIR)/target/emacs/eln-bench" "$(abspath $(ARM_OUT))/lispect-emacs" eln "$(EMACS_SOURCE)" > target/emacs/eln-build.tsv
	@cut -f1-3 target/emacs/eln-build.tsv
	cp "$(EMACS_SOURCE)/lisp/obarray.el" target/emacs/eln-bench/
	$(ARM_OUT)/lispect-emacs eln target/emacs/eln-bench/obarray.el target/emacs/eln-bench/obarray.lp.eln
	$(ARM_OUT)/lispect run bench/emacs/verify.lisp "$(EMACS_SOURCE)" "$(CURDIR)/target/emacs/eln-bench" eln > target/emacs/eln-verified.tsv
	@cat target/emacs/eln-verified.tsv

.PHONY: emacs-editor test-emacs-editor
EDITOR_OUT ?= target/emacs/editor
emacs-editor: emacs-module
	@test -f "$(EMACS_SOURCE)/lisp/simple.el"
	mkdir -p $(EDITOR_OUT)
	$(ARM_OUT)/lispect-emacs extract-editor "$(EMACS_SOURCE)" > $(EDITOR_OUT)/commands.el
	$(ARM_OUT)/lispect-emacs eln-strict $(EDITOR_OUT)/commands.el $(EDITOR_OUT)/commands.eln "--emacs=$(EMACS_TARGET)"

test-emacs-editor: emacs-editor
	LISPECT_EDITOR_ELN="$(abspath $(EDITOR_OUT))/commands.eln" "$(EMACS_TARGET)" -Q --batch -l tests/emacs-editor.el
	LISPECT_EDITOR_ELN="$(abspath $(EDITOR_OUT))/commands.eln" "$(EMACS_TARGET)" -Q --batch -l tests/emacs-word-count.el
	LISPECT_EDITOR_DIR="$(abspath $(EDITOR_OUT))" "$(EMACS_TARGET)" -Q --batch -l bench/emacs/editor-driver.el

# Exercise both compiler frontends without an Emacs installation or source tree.
.PHONY: test-emacs-tools
test-emacs-tools: emacs-module emacs-core
	/bin/sh tests/emacs-standalone-native.sh "$(abspath $(ARM_OUT))/lispect"
	python3 tests/emacs-abi.py "$(ARM_OUT)/lispect-emacs"
	python3 tests/emacs-resume.py
	python3 tests/emacs-source.py
	python3 tests/emacs-plan.py
	python3 -B tests/emacs-native-plan.py
	python3 -B tests/emacs-standalone.py
	python3 -B tests/emacs-remaining.py
	python3 -B tests/emacs-capture.py
	python3 -B tests/emacs-dump.py
	python3 tests/emacs-unit.py "$(ARM_OUT)/lispect-unit"
	python3 tests/emacs-rebuild.py "$(ARM_OUT)/lispect-unit"
	python3 -B tests/emacs-hotpaths.py "$(ARM_OUT)/lispect-core" "$(ARM_OUT)/lispect-unit"
	python3 bench/emacs/core/flow-check.py
	python3 bench/emacs/core/memory-check.py $(ARM_OUT)/lispect-core
	python3 bench/emacs/core/timsort-check.py $(ARM_OUT)/lispect-core
	python3 bench/emacs/core/primitives-check.py $(ARM_OUT)/lispect-core
	cat compiler/emacs-heap.lisp bench/emacs/core/heap-control.lisp | $(ARM_OUT)/lispect run -
	@set -eu; dir=$$(mktemp -d "$(abspath $(ARM_OUT))/emacs.XXXXXXXX"); \
	trap 'rm -rf "$$dir"' EXIT; \
	printf '%s\n' 'long span(long a,long b){if(a>b)return a-b;return b-a;}' > "$$dir/span.c"; \
	$(ARM_OUT)/lispect-core build "$$dir/span.c" -o "$$dir/span.o"; \
	nm -gU "$$dir/span.o" | grep -q ' _rt_lp_span$$'

.PHONY: emacs-core
emacs-core: $(ARM_OUT)/lispect-core $(ARM_OUT)/lispect-unit

DARWIN_OBJECT_SOURCES = compiler/emacs-macho.lisp compiler/emacs-object.lisp compiler/emacs-asm.lisp compiler/emacs-stack-validation.lisp
$(ARM_OUT)/lispect-unit: $(ARM_OUT)/lispect $(DARWIN_OBJECT_SOURCES) compiler/emacs-ssa-arm64.lisp compiler/llvm-import.lisp compiler/native-ir.lisp compiler/ir-rewrite.lisp compiler/ir-arm64.lisp compiler/emacs-import.lisp compiler/emacs-unit.lisp compiler/emacs-link.lisp compiler/ir-c-family.lisp compiler/ir-c-reductions.lisp compiler/ir-c-words.lisp compiler/ir-c-effects.lisp compiler/ir-c-loops.lisp compiler/ir-cli.lisp $(SOURCE)
	set -eo pipefail; { \
	  sed '$$d' $(SOURCE); \
	  cat compiler/llvm-import.lisp compiler/native-ir.lisp compiler/ir-rewrite.lisp compiler/ir-arm64.lisp compiler/emacs-import.lisp compiler/emacs-unit.lisp $(DARWIN_OBJECT_SOURCES); \
	  sed '$$d' compiler/emacs-ssa-arm64.lisp; \
	  sed '$$d' compiler/emacs-link.lisp; \
	  cat compiler/ir-c-family.lisp compiler/ir-c-reductions.lisp compiler/ir-c-words.lisp compiler/ir-c-effects.lisp compiler/ir-c-loops.lisp compiler/ir-cli.lisp; \
	} | $(ARM_OUT)/lispect build --arm64 - -o "$@.tmp"; mv -f "$@.tmp" "$@"

# The comparison harness also builds small programs from this source.
# The direct compile route needs only the resulting executable.
EMACS_CORE_STREAM = $(if $(filter 1,$(EMACS_TOOL_BOOTSTRAP)),,tee $(ARM_OUT)/core-tool.lisp |)
$(ARM_OUT)/lispect-core: $(ARM_OUT)/lispect compiler/emacs-core.lisp compiler/emacs-heap.lisp compiler/emacs-memory.lisp compiler/emacs-memory-check.lisp compiler/emacs-flow.lisp compiler/emacs-posix.lisp compiler/emacs-sort.lisp compiler/emacs-defun.lisp compiler/emacs-llvm.lisp emacs/alloc.lisp emacs/sort.lisp emacs/region-cache.lisp emacs/registry.lisp emacs/mark-stack.lisp compiler/emacs-heap-bridge.lisp bootstrap/native.lisp $(SOURCE)
	set -eo pipefail; { \
	  sed '$$d' $(SOURCE); \
	  sed '$$d' bootstrap/native.lisp; \
	  printf '%s\n' '(defun hp-source () str "'; \
	  sed 's/\\/\\\\/g; s/"/\\"/g' compiler/emacs-heap.lisp; \
	  printf '%s\n' '")'; \
	  printf '%s\n' '(defun hp-memory-source () str "'; \
	  sed 's/\\/\\\\/g; s/"/\\"/g' compiler/emacs-memory.lisp; \
	  printf '%s\n' '")'; \
	  printf '%s\n' '(defun hp-emacs-source () str "'; \
	  sed 's/\\/\\\\/g; s/"/\\"/g' emacs/alloc.lisp emacs/sort.lisp emacs/region-cache.lisp emacs/registry.lisp emacs/mark-stack.lisp; \
	  printf '%s\n' '")'; \
	  cat compiler/emacs-memory-check.lisp compiler/emacs-flow.lisp compiler/emacs-posix.lisp compiler/emacs-sort.lisp compiler/emacs-defun.lisp compiler/emacs-llvm.lisp compiler/emacs-heap-bridge.lisp compiler/emacs-core.lisp; \
	} | $(EMACS_CORE_STREAM) $(ARM_OUT)/lispect build --arm64 - -o "$@.tmp"; mv -f "$@.tmp" "$@"

# Regenerate the optimized translation units in an isolated directory.
# Only the Emacs copy in a fresh CORE_WORK is ever rebuilt.
CORE_WORK ?= $(CURDIR)/target/emacs-core
CORE_GEN = $(CORE_WORK)/generated
CORE_TOOL = $(abspath $(ARM_OUT))/lispect-core
CORE_JOBS ?= 7
CORE_FILES = lisp.h data.c casefiddle.c casetab.c chartab.c charset.c buffer.c marker.c editfns.c window.c lread.c treesit.c fns.c syntax.c floatfns.c image.c keyboard.c process.c xdisp.c font.c macfont.m nsterm.m alloc.c insdel.c search.c character.c bidi.c dispnew.c frame.c
.PHONY: prepare-emacs-core test-emacs-core build-emacs-core check-emacs-apps benchmark-emacs-core
prepare-emacs-core: emacs-core
	@test -n "$(EMACS_SOURCE)" && test -d "$(EMACS_SOURCE)/src"
	cd "$(EMACS_SOURCE)/src" && shasum -a 256 -c "$(CURDIR)/bench/emacs/core/source.sha256"
	mkdir -p "$(CORE_GEN)"
	"$(CORE_TOOL)" font-lock "$(EMACS_SOURCE)/lisp/font-lock.el" > "$(CORE_GEN)/font-lock.el"
	"$(CORE_TOOL)" translate "$(EMACS_SOURCE)/src" "$$(xcrun --show-sdk-path)/System/Library/Frameworks/AppKit.framework/Headers" > "$(CORE_GEN)/core.lisp"
	"$(CORE_TOOL)" header "$(CORE_GEN)/core.lisp" > "$(CORE_GEN)/lispect-core.h"
	"$(CORE_TOOL)" assembly "$(CORE_GEN)/core.lisp" > "$(CORE_GEN)/core.s"
	as -arch arm64 -o "$(CORE_GEN)/core.o" "$(CORE_GEN)/core.s"
	"$(CORE_TOOL)" posix "$(EMACS_SOURCE)/src" > "$(CORE_GEN)/posix.lisp"
	"$(CORE_TOOL)" posix-assembly "$(CORE_GEN)/posix.lisp" > "$(CORE_GEN)/posix.s"
	as -arch arm64 -o "$(CORE_GEN)/posix.o" "$(CORE_GEN)/posix.s"
	"$(CORE_TOOL)" emacs-base - > "$(CORE_GEN)/emacs.s"
	python3 -B tools/emacs-import.py "$(CORE_TOOL)" "$(EMACS_SOURCE)/src" "$(CORE_GEN)"
	cat emacs/primitives.lisp "$(CORE_GEN)/primitives.lisp" | "$(CORE_TOOL)" defun-ir - > "$(CORE_GEN)/primitives.ll"
	"$(ARM_OUT)/lispect-unit" emacs/defun-abi.lisp >> "$(CORE_GEN)/primitives.ll"
	clang -arch arm64 -O3 -Xclang -llvm-verify-each -Wno-override-module -x ir -c "$(CORE_GEN)/primitives.ll" -o "$(CORE_GEN)/primitives.o"
	"$(CORE_TOOL)" sort-ir emacs/timsort.lisp > "$(CORE_GEN)/sort.ll"
	"$(ARM_OUT)/lispect-unit" emacs/sort-abi.lisp >> "$(CORE_GEN)/sort.ll"
	clang -arch arm64 -O3 -Xclang -llvm-verify-each -Wno-override-module -x ir -c "$(CORE_GEN)/sort.ll" -o "$(CORE_GEN)/sort.o"
	"$(CORE_TOOL)" mark-ir - > "$(CORE_GEN)/lispect-mark.ll"
	"$(ARM_OUT)/lispect-unit" emacs/mark-abi.lisp > "$(CORE_GEN)/emacs-mark.ll"
	cp tools/emacs-alloc.mk "$(CORE_GEN)/lispect-alloc.mk"
	cp tools/emacs-units.mk "$(CORE_GEN)/lispect-units.mk"
	cp tools/native-unit.py $(ARM_OUT)/lispect-unit "$(CORE_GEN)/"
	cat bench/emacs/core/mark-host.ll "$(CORE_GEN)/lispect-mark.ll" "$(CORE_GEN)/emacs-mark.ll" > "$(CORE_GEN)/mark-check.ll"
	clang -arch arm64 -O3 -Xclang -llvm-verify-each -Wno-override-module -x ir -c "$(CORE_GEN)/mark-check.ll" -o "$(CORE_GEN)/mark-check.o"
	as -arch arm64 -o "$(CORE_GEN)/emacs.o" "$(CORE_GEN)/emacs.s"

# Compile the harness generator once, but check the current inputs on every run.
$(ARM_OUT)/emacs-core-check: $(ARM_OUT)/lispect-core bench/emacs/core/check.lisp
	sed '$$d' $(ARM_OUT)/core-tool.lisp > $@.lisp
	cat bench/emacs/core/check.lisp >> $@.lisp
	$(ARM_OUT)/lispect build --arm64 $@.lisp -o $@

.PHONY: verify-emacs-gap verify-emacs-heap sanitize-emacs-core
verify-emacs-gap: prepare-emacs-core
	sed -n '/^(defun lp_gap_valid/,/   (defun lp_extent /{ /lp_extent /!p; }' "$(CORE_GEN)/core.lisp" > "$(CORE_GEN)/gap.lisp"
	cat bench/emacs/core/gap-laws.lisp >> "$(CORE_GEN)/gap.lisp"
	$(ARM_OUT)/lispect verify "$(CORE_GEN)/gap.lisp"

verify-emacs-heap: prepare-emacs-core
	sed -n '/(defun lp_extent /,/(defun lp_min_size /{ /lp_min_size /!p; }' "$(CORE_GEN)/core.lisp" > "$(CORE_GEN)/heap.lisp"
	sed '/^(defun lp_os_alloc /,$$d' compiler/emacs-memory.lisp >> "$(CORE_GEN)/heap.lisp"
	cat bench/emacs/core/heap-laws.lisp >> "$(CORE_GEN)/heap.lisp"
	$(ARM_OUT)/lispect check --safe "$(CORE_GEN)/heap.lisp"

sanitize-emacs-core: test-emacs-core
	cd "$(CORE_GEN)" && clang -arch arm64 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all check.m core.o -o check-san && ./check-san
	sed -E '/^define /s/\{$$/sanitize_address {/' "$(CORE_GEN)/mark-check.ll" > "$(CORE_GEN)/mark-san.ll"
	clang -arch arm64 -O1 -fsanitize=address -Xclang -llvm-verify-each -Wno-override-module -x ir -c "$(CORE_GEN)/mark-san.ll" -o "$(CORE_GEN)/mark-san.o"
	nm -u "$(CORE_GEN)/mark-san.o" | grep -q asan_report_load
	sed -E '/^define /s/\{$$/sanitize_address {/' "$(CORE_GEN)/sort.ll" > "$(CORE_GEN)/sort-san.ll"
	clang -arch arm64 -O1 -fsanitize=address -Xclang -llvm-verify-each -Wno-override-module -x ir -c "$(CORE_GEN)/sort-san.ll" -o "$(CORE_GEN)/sort-san.o"
	nm -u "$(CORE_GEN)/sort-san.o" | grep -q asan_report_load
	sed -E '/^define /s/\{$$/sanitize_address {/' "$(CORE_GEN)/primitives.ll" > "$(CORE_GEN)/primitives-san.ll"
	clang -arch arm64 -O1 -fsanitize=address -Xclang -llvm-verify-each -Wno-override-module -x ir -c "$(CORE_GEN)/primitives-san.ll" -o "$(CORE_GEN)/primitives-san.o"
	nm -u "$(CORE_GEN)/primitives-san.o" | grep -q asan_report_store
	clang -std=gnu23 -arch arm64 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all bench/emacs/core/primitives-check.c "$(CORE_GEN)/primitives-san.o" -o "$(CORE_GEN)/primitives-san"
	"$(CORE_GEN)/primitives-san"
	clang -std=gnu23 -arch arm64 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -I"$(CORE_GEN)" bench/emacs/core/heap-check.c "$(CORE_GEN)/core.o" "$(CORE_GEN)/emacs.o" "$(CORE_GEN)/mark-san.o" -o "$(CORE_GEN)/heap-san"
	"$(CORE_GEN)/heap-san"
	clang -std=gnu23 -arch arm64 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -I"$(CORE_GEN)" bench/emacs/core/registry-check.c "$(CORE_GEN)/core.o" "$(CORE_GEN)/emacs.o" "$(CORE_GEN)/mark-san.o" "$(CORE_GEN)/sort-san.o" -o "$(CORE_GEN)/registry-san"
	"$(CORE_GEN)/registry-san"

test-emacs-core: prepare-emacs-core $(ARM_OUT)/emacs-core-check
	python3 bench/emacs/core/primitives-check.py "$(CORE_TOOL)" "$(EMACS_SOURCE)/src"
	clang -std=gnu23 -arch arm64 -O2 bench/emacs/core/posix-check.c "$(CORE_GEN)/core.o" "$(CORE_GEN)/posix.o" -o "$(CORE_GEN)/posix-check"
	"$(CORE_GEN)/posix-check"
	clang -std=gnu23 -arch arm64 -O2 bench/emacs/core/primitives-check.c "$(CORE_GEN)/primitives.o" -o "$(CORE_GEN)/primitives-check"
	"$(CORE_GEN)/primitives-check"
	awk '/^  ptrdiff_t capacity = HASH_TABLE_SIZE/ { emit=1 } emit && /^h = h->next_weak;/ { exit } emit { print }' "$(CORE_GEN)/alloc.c" > "$(CORE_GEN)/links-under-test.inc"
	awk '/^powerloop \(/ {print "static int"; show=1} /^merge_compute_minrun \(/ {print "static ptrdiff_t"; show=1} show; /^}/ {show=0}' "$(EMACS_SOURCE)/src/sort.c" > "$(CORE_GEN)/sort-original.inc"
	awk -f bench/emacs/core/registry.awk "$(CORE_GEN)/alloc.c" > "$(CORE_GEN)/registry-under-test.inc"
	clang -std=gnu23 -arch arm64 -O2 -I"$(CORE_GEN)" bench/emacs/core/registry-check.c "$(CORE_GEN)/core.o" "$(CORE_GEN)/emacs.o" "$(CORE_GEN)/mark-check.o" "$(CORE_GEN)/sort.o" -o "$(CORE_GEN)/registry-check"
	"$(CORE_GEN)/registry-check"
	sed -n '/^lp_mark_run (Lisp_Object /,/^\/\* Traverse and mark objects/{ /^\/\* Traverse and mark objects/!p; }' "$(CORE_GEN)/alloc.c" > "$(CORE_GEN)/mark-under-test.inc"
	sed -n '/^#if !HAVE_ALIGNED_ALLOC/,/^\/\* Number of intervals allocated/{ /^\/\* Number of intervals allocated/!p; }' \
	  "$(CORE_GEN)/alloc.c" > "$(CORE_GEN)/heap-under-test.inc"
	clang -std=gnu23 -arch arm64 -O2 -I"$(CORE_GEN)" bench/emacs/core/heap-check.c "$(CORE_GEN)/core.o" "$(CORE_GEN)/emacs.o" "$(CORE_GEN)/mark-check.o" -o "$(CORE_GEN)/heap-check"
	"$(CORE_GEN)/heap-check"
	sed '/^#include/d' "$(EMACS_SOURCE)/src/region-cache.c" > "$(CORE_GEN)/region-original.inc"
	clang -std=gnu23 -arch arm64 -O2 -I"$(CORE_GEN)" -I"$(EMACS_SOURCE)/src" bench/emacs/core/region-check.c "$(CORE_GEN)/core.o" "$(CORE_GEN)/emacs.o" "$(CORE_GEN)/mark-check.o" -o "$(CORE_GEN)/region-check"
	"$(CORE_GEN)/region-check"
	$(ARM_OUT)/emacs-core-check "$(EMACS_SOURCE)/src" "$(CORE_GEN)" > "$(CORE_GEN)/check.m"
	cd "$(CORE_GEN)" && clang -arch arm64 -O2 check.m core.o -o check && ./check
	printf '%s\n' 'long span(long a, long b) { if (a>b) return a-b; return b-a; }' \
	  '- (NSInteger)sum:(NSInteger)x with:(NSInteger)y {return x+y;}' | "$(CORE_TOOL)" convert - > "$(CORE_WORK)/example.lisp"
	@test "$$({ cat "$(CORE_WORK)/example.lisp"; echo '(print (+ (lp_span -2 9) (lp_sum_with 10 21)))'; } | $(ARM_OUT)/lispect run -)" = 42
	printf '%s\n' 'int narrow(int n){return n;}' 'bool truth(bool b){b=7;return b==1;}' \
	  'long nested(long v){return narrow(v)+truth(0)+(v%5);}' | "$(CORE_TOOL)" convert - > "$(CORE_WORK)/nested.lisp"
	@test "$$({ cat "$(CORE_WORK)/nested.lisp"; echo '(print (lp_nested 4294967295))'; } | $(ARM_OUT)/lispect run -)" = 0
	@! printf 'int f(int x){return x;} int g(int y){return f(y,1);}\n' | "$(CORE_TOOL)" convert - > /dev/null 2>&1
	@! printf 'int f(int x){return x;} int g(int f){return f(7);}\n' | "$(CORE_TOOL)" convert - > /dev/null 2>&1
	@! printf 'int unsupported(int x){return unknown(x);}\n' | "$(CORE_TOOL)" convert - > /dev/null 2>&1

build-emacs-core: test-emacs-core
	@set -eu; work="$(abspath $(CORE_WORK))"; \
	test ! -e "$$work/src" && test ! -e "$$work/Standard.app" && test ! -e "$$work/Lispect.app" || \
	  { echo 'Choose a fresh CORE_WORK for a new build' >&2; exit 1; }; \
	export PATH="/opt/homebrew/opt/texinfo/bin:/opt/homebrew/bin:$$PATH"; \
	export SDKROOT="$$(xcrun --show-sdk-path)" HOMEBREW_NO_AUTO_UPDATE=1; \
	export CPPFLAGS="-I/opt/homebrew/include" LDFLAGS="-L/opt/homebrew/lib -L/opt/homebrew/lib/gcc/current"; \
	cp -R "$(EMACS_SOURCE)" "$$work/src"; cd "$$work/src"; \
	./autogen.sh > ../autogen.log 2>&1; \
	./configure --with-ns --with-native-compilation=yes --with-tree-sitter --with-gnutls \
	  --prefix="$$work/prefix" CFLAGS=-O2 > ../configure.log 2>&1; \
	$(MAKE) -j$(CORE_JOBS) > ../build.log 2>&1; $(MAKE) install > ../install.log 2>&1; \
	cp -R nextstep/Emacs.app "$$work/Standard.app"; \
	cp "$$work/generated/font-lock.el" lisp/font-lock.el; \
	mkdir -p "$$work/units"; \
	cp "$$work/generated/primitives.o" src/lispect-primitives.o; \
	cp "$$work/generated/sort.o" src/lispect-sort.o; \
	cp "$$work/generated/emacs.o" src/lispect-port.o; cp "$$work/generated/posix.o" src/lispect-posix.o; \
	for f in $(filter-out alloc.c,$(CORE_FILES)) lispect-core.h lispect-mark.ll emacs-mark.ll lispect-alloc.mk lispect-units.mk native-unit.py lispect-unit; do cp "$$work/generated/$$f" "src/$$f"; done; \
	cp "$$work/generated/alloc-host.c" src/alloc.c; \
	grep -q '^TERMCAP_OBJ=terminfo.o$$' src/Makefile; \
	sed -i.lispect 's/^obj = $$(doc_obj) /obj = $$(filter-out region-cache.o dynlib.o sort.o,$$(doc_obj)) lispect-port.o lispect-posix.o lispect-sort.o lispect-primitives.o /;s/^TERMCAP_OBJ=@TERMCAP_OBJ@$$/TERMCAP_OBJ=/' src/Makefile.in; \
	printf '\ninclude lispect-units.mk\ninclude lispect-alloc.mk\n' >> src/Makefile.in; \
	./config.status src/Makefile; \
	grep -q '^obj = .*lispect-port.o lispect-posix.o lispect-sort.o lispect-primitives.o' src/Makefile; grep -q '^TERMCAP_OBJ=$$' src/Makefile; \
	$(MAKE) -C src -W pdumper.c -W alloc.c -j2 CFLAGS="-O2 -flto=thin" alloc.o pdumper.o > ../mark-build.log 2>&1; \
	$(MAKE) -j$(CORE_JOBS) LD_SWITCH_SYSTEM="$$work/generated/core.o" > ../candidate.log 2>&1; \
	$(MAKE) -C src lispect-manifest >> ../candidate.log 2>&1; \
	cp -R "$$work/Standard.app" "$$work/Lispect.app"; \
	cp lisp/font-lock.elc "$$work/Lispect.app/Contents/Resources/lisp/"; \
	gzip -nc lisp/font-lock.el > "$$work/Lispect.app/Contents/Resources/lisp/font-lock.el.gz"; \
	for eln in native-lisp/*/preloaded/font-lock-????????-????????.eln; do \
	  cp "$$eln" "$$work/Lispect.app/Contents/Frameworks/$$eln"; \
	done; \
	cp src/emacs "$$work/Lispect.app/Contents/MacOS/Emacs"; \
	cp src/emacs.pdmp "$$work/Lispect.app/Contents/MacOS/libexec/Emacs.pdmp"; \
	for v in Standard Lispect; do \
	  codesign --force --deep --sign - "$$work/$$v.app"; \
	  codesign --verify --deep --strict "$$work/$$v.app"; \
	done

check-emacs-apps:
	python3 bench/emacs/core/units.py "$(CORE_WORK)"
	python3 bench/emacs/core/primitives-link.py "$(CORE_WORK)"
	@set -eu; export EMACS_SOURCE="$(EMACS_SOURCE)"; test -d "$$EMACS_SOURCE/test/src"; \
	for app in Standard Lispect; do \
	  exe="$(CORE_WORK)/$$app.app/Contents/MacOS/Emacs"; \
	  "$$exe" -Q --batch -l ert -l "$$EMACS_SOURCE/test/src/data-tests.el" -f ert-run-tests-batch-and-exit > "$(CORE_WORK)/$$app.data" 2>&1; \
	  tail -3 "$(CORE_WORK)/$$app.data"; \
	  "$$exe" -Q --batch -l bench/emacs/core/primitives.el > "$(CORE_WORK)/$$app.primitives"; \
	  "$$exe" -Q --batch -l bench/emacs/core/heap.el; \
	  "$$exe" -Q --batch -l bench/emacs/core/font-lock-check.el; \
	  "$$exe" -Q --batch -l bench/emacs/core/stress.el; \
	  "$$exe" -Q --batch -l bench/emacs/core/buffer.el > "$(CORE_WORK)/$$app.buffer"; \
	  "$$exe" -Q --batch -l bench/emacs/core/ert.el > "$(CORE_WORK)/$$app.ert" 2>&1; \
	  tail -3 "$(CORE_WORK)/$$app.ert"; \
	done
	cmp "$(CORE_WORK)/Standard.primitives" "$(CORE_WORK)/Lispect.primitives"
	cmp "$(CORE_WORK)/Standard.buffer" "$(CORE_WORK)/Lispect.buffer"
	"$(CORE_WORK)/Lispect.app/Contents/MacOS/Emacs" -Q --batch -l bench/emacs/core/timsort.el

.PHONY: check-emacs-font-startup
check-emacs-font-startup:
	@set -eu; work="$(abspath $(CORE_WORK))"; \
	for app in Standard Lispect; do \
	  LP_CORE_RESULT="$$work/$$app.fonts" "$$work/$$app.app/Contents/MacOS/Emacs" \
	    -Q --no-splash --no-desktop -l "$(CURDIR)/bench/emacs/core/font-startup.el"; \
	done
	cmp "$(CORE_WORK)/Standard.fonts" "$(CORE_WORK)/Lispect.fonts"

.PHONY: check-emacs-eln-gc
check-emacs-eln-gc: emacs-module
	@set -eu; exe="$(abspath $(CORE_WORK))/Lispect.app/Contents/MacOS/Emacs"; \
	file="$(abspath $(CORE_WORK))/gc.eln"; \
	$(ARM_OUT)/lispect-emacs eln-strict bench/emacs/core/eln-gc.el "$$file" "--emacs=$$exe"; \
	for run in 1 2 3 4 5; do \
	  for fn in lp-gc-control lp-gc-integers lp-gc-pair lp-gc-length lp-gc-list; do \
	    "$$exe" -Q --batch -l bench/emacs/core/eln-gc-check.el "$$file" "$$fn" 1000000; \
	  done; \
	done

.PHONY: benchmark-emacs-scans benchmark-emacs-heap benchmark-emacs-weak benchmark-emacs-links
CORE_REFERENCE ?= Standard
benchmark-emacs-heap:
	python3 bench/emacs/core/heap-bench.py "$(CORE_WORK)" "$(CORE_REFERENCE)"

benchmark-emacs-links:
	python3 bench/emacs/core/heap-bench.py "$(CORE_WORK)" "$(CORE_REFERENCE)" --links

benchmark-emacs-weak:
	python3 bench/emacs/core/heap-bench.py "$(CORE_WORK)" "$(CORE_REFERENCE)" --weak

benchmark-emacs-scans:
	@set -eu; work="$(abspath $(CORE_WORK))"; \
	for round in 1 2 3 4 5; do \
	  case $$round in 2|4) order="Lispect $(CORE_REFERENCE)";; *) order="$(CORE_REFERENCE) Lispect";; esac; \
	  for app in $$order; do \
	    result="$$work/$$app.$$round.scans"; \
	    "$$work/$$app.app/Contents/MacOS/Emacs" -Q --batch -l bench/emacs/core/scans.el > "$$result"; \
	    cut -f1,3 "$$result" > "$$result.answers"; \
	    cmp "$$work/$(CORE_REFERENCE).1.scans.answers" "$$result.answers"; \
	    printf '%s %s\n' "$$app" "$$round"; cut -f1-2 "$$result"; \
	  done; \
	done

benchmark-emacs-core: emacs-core
	@set -eu; work="$(abspath $(CORE_WORK))"; \
	for mode in run gui; do \
	  for pair in Standard.1 Lispect.1 Lispect.2 Standard.2; do \
	    app=$${pair%.*}; i=$${pair#*.}; exe="$$work/$$app.app/Contents/MacOS/Emacs"; \
	    if test "$$mode" = run; then \
	      "$$exe" -Q --batch -l bench/emacs/core/runtime.el > "$$work/$$app.run$$i.tsv" 2>"$$work/$$app.run$$i.err"; \
	    else \
	      export LP_CORE_RESULT="$$work/$$pair.gui.tsv"; \
	      "$$exe" -Q --no-splash --no-desktop -T "Lispect Core $$pair" -l "$(CURDIR)/bench/emacs/core/gui.el"; \
	    fi; \
	  done; \
	done
	sed '$$d' $(ARM_OUT)/core-tool.lisp > "$(CORE_WORK)/results.lisp"
	cat bench/emacs/core/results.lisp >> "$(CORE_WORK)/results.lisp"
	$(ARM_OUT)/lispect run "$(CORE_WORK)/results.lisp" "$(CORE_WORK)" > "$(CORE_WORK)/results.tsv"
	cat "$(CORE_WORK)/results.tsv"

# Run the original driver and the isolated DEFTEST diagnostic separately.
ANSI_ROOT ?= target/compat/ansi-test
ANSI_JOBS ?= 6
COMPAT_OUT ?= target/compat
.PHONY: test-ansi ansi-report test-ansi-cases test-emacs-compat
test-ansi: cl-image
	cd "$(ANSI_ROOT)" && "$(abspath $(ARM_OUT))/lispect-cl" --require-true doit.lsp

$(COMPAT_OUT)/ansi-driver: $(ARM_OUT)/lispect $(SOURCE) tests/ansi.lisp tests/harness.lisp
	mkdir -p "$(COMPAT_OUT)"
	sed '$$d' $(SOURCE) > "$@.lisp"
	cat tests/harness.lisp tests/ansi.lisp >> "$@.lisp"
	$(ARM_OUT)/lispect build "$@.lisp" -o "$@"

ansi-report: $(COMPAT_OUT)/ansi-driver
	@set -eu; test -f "$(ANSI_ROOT)/doit.lsp"; \
	export root="$(abspath $(ANSI_ROOT))" lp="$(abspath $(ARM_OUT))/lispect" driver="$(abspath $<)"; \
	export run=$$(mktemp -d "$(abspath $(COMPAT_OUT))/cases.XXXXXXXX"); \
	xargs -n 1 -P "$(ANSI_JOBS)" sh -ec '"$$driver" "$$lp" "$$root" "$$1" > "$$run/$${1##*/}.tsv"' sh < tests/ansi-files.txt; \
	LC_ALL=C sort "$$run/"*.lsp.tsv > "$$run/results.tsv"; \
	expected=$$(cd "$$root" && xargs grep -ih '^ *(deftest ' < "$(CURDIR)/tests/ansi-files.txt" | wc -l); \
	awk -F '\t' -v expected="$$expected" '$$3=="PASS"{p++} $$3~/^MISMATCH/{m++} $$3=="TIMEOUT"{t++} END{print NR,"cases,",p+0,"passed,",m+0,"mismatches,",t+0,"timeouts,",NR-p-m-t,"errors"; if (!NR || NR!=expected) exit 1}' "$$run/results.tsv"; \
	cp "$$run/results.tsv" "$(COMPAT_OUT)/ansi.tsv"
test-ansi-cases: ansi-report
	@awk -F '\t' '$$3!="PASS"{exit 1}' "$(COMPAT_OUT)/ansi.tsv"

EMACS_TARGET ?= emacs
test-emacs-compat: emacs-module
	@set -eu; test -f "$(EMACS_SOURCE)/lisp/rot13.el"; mkdir -p "$(COMPAT_OUT)"; \
	tool="$(abspath $(ARM_OUT))/lispect-emacs"; lp="$(abspath $(ARM_OUT))/lispect"; \
	id=$$("$$tool" abi "--emacs=$(EMACS_TARGET)"); dir="$(abspath $(COMPAT_OUT))/$$id"; mkdir -p "$$dir"; \
	"$$lp" run tests/emacs-native.lisp "$$tool" "$$dir/strict.eln" "$(EMACS_TARGET)"; \
	for path in lisp/calendar/cal-french lisp/calendar/cal-mayan lisp/emacs-lisp/seq lisp/emacs-lisp/range \
	            lisp/nxml/nxml-util lisp/rot13 lisp/obarray test/src/comp-resources/comp-test-pure; do \
	  base="$$dir/$${path##*/}"; cp "$(EMACS_SOURCE)/$$path.el" "$$base.el"; \
	  "$$tool" eln "$$base.el" "$$base.lp.eln" "--emacs=$(EMACS_TARGET)" "--deps=$(EMACS_SOURCE)/lisp/calendar"; \
	done; \
	"$$lp" run bench/emacs/verify.lisp "$(EMACS_SOURCE)" "$$dir" eln "$(EMACS_TARGET)" > "$$dir/verified.tsv"; \
	cat "$$dir/verified.tsv"; \
	awk -F '\t' 'NR>1{if ($$2!=$$3) exit 1; n+=$$3; t+=$$5} END{if (NR!=9 || !n || !t) exit 1}' "$$dir/verified.tsv"

.PHONY: test-compat-integers
test-compat-integers: arm64
	mkdir -p "$(COMPAT_OUT)"
	sbcl --noinform --no-sysinit --no-userinit --non-interactive --eval '(setq *print-pretty* nil)' --load bench/compat/integers.cl > "$(COMPAT_OUT)/sbcl.out"
	$(ARM_OUT)/lispect build bench/compat/integers.cl -o "$(COMPAT_OUT)/integers"
	"$(COMPAT_OUT)/integers" > "$(COMPAT_OUT)/lispect.out"
	cmp "$(COMPAT_OUT)/sbcl.out" "$(COMPAT_OUT)/lispect.out"

# Stateful Common Lisp evaluation with shared numeric and value operations.
CL_IMAGE = compiler/sbcl/generated.lisp compiler/sbcl/direct-printer.lisp compiler/sbcl/direct-time.lisp compiler/sbcl/direct-number.lisp compiler/sbcl/direct-environment.lisp compiler/sbcl/runtime.lisp compiler/sbcl/host.lisp \
           compiler/sbcl/policy.lisp compiler/sbcl/policy-api.lisp \
           compiler/sbcl/fun-info.lisp compiler/sbcl/generator-api.lisp compiler/sbcl/arm64-vop.lisp \
           compiler/sbcl/vop-records.lisp compiler/sbcl/vop-records-api.lisp \
           compiler/sbcl/load-costs.lisp compiler/sbcl/load-costs-api.lisp \
           compiler/sbcl/operand-parse.lisp compiler/sbcl/operand-api.lisp compiler/sbcl/meta-vmdef.lisp \
           compiler/sbcl/ref-ordering.lisp compiler/sbcl/ref-ordering-api.lisp \
           compiler/sbcl/sset.lisp compiler/sbcl/sset-api.lisp \
           compiler/sbcl/ltn-select.lisp compiler/sbcl/ltn-select-api.lisp \
           compiler/sbcl/ltn.lisp compiler/sbcl/control.lisp compiler/sbcl/ir2-flow.lisp compiler/sbcl/ir2-flow-api.lisp \
           compiler/sbcl/ir1-namespace.lisp compiler/sbcl/ir1-namespace-api.lisp \
           compiler/sbcl/load-code.lisp compiler/sbcl/fasl-header.lisp compiler/sbcl/fop-stack.lisp compiler/sbcl/fop-symbols.lisp compiler/sbcl/dump-literal.lisp compiler/sbcl/fasl-group-api.lisp \
           compiler/sbcl/debug-dump.lisp compiler/sbcl/debug-fun.lisp compiler/sbcl/debug-dump-api.lisp \
           compiler/sbcl/dump-code.lisp compiler/sbcl/dump-component.lisp \
           compiler/sbcl/code-fop.lisp compiler/sbcl/code-stack.lisp compiler/sbcl/genesis-code.lisp compiler/sbcl/core-code.lisp compiler/sbcl/code-fop-api.lisp \
           compiler/sbcl/code-fixups.lisp compiler/sbcl/code-fixups-api.lisp \
           compiler/sbcl/arm64-inline.lisp compiler/sbcl/arm64-constant.lisp compiler/sbcl/arm64-entry.lisp compiler/sbcl/entry.lisp compiler/sbcl/entry-api.lisp \
           compiler/sbcl/ir2-branch.lisp compiler/sbcl/ir2-branch-api.lisp compiler/sbcl/ir2-block.lisp \
           compiler/sbcl/arm64-conditional-move.lisp compiler/sbcl/arm64-conditional-api.lisp \
           compiler/sbcl/ir2-template.lisp compiler/sbcl/ir2-template-api.lisp \
           compiler/sbcl/ir2tran.lisp compiler/sbcl/ir2tran-api.lisp compiler/sbcl/arm64-move.lisp \
           compiler/sbcl/sc-offset.lisp compiler/sbcl/arg-location.lisp compiler/sbcl/arg-location-api.lisp \
           compiler/sbcl/static-syms.lisp compiler/sbcl/constant-tn.lisp compiler/sbcl/constant-tn-api.lisp \
           compiler/sbcl/ir1-functional.lisp compiler/sbcl/ir1-functional-api.lisp \
           compiler/sbcl/block-walk.lisp compiler/sbcl/ltn-block.lisp compiler/sbcl/block-api.lisp \
           compiler/sbcl/saptran.lisp compiler/sbcl/arm64-sap-defs.lisp compiler/sbcl/arm64-sap.lisp compiler/sbcl/arm64-sap-api.lisp \
           compiler/sbcl/arm64-binops.lisp compiler/sbcl/arm64-binop-constant.lisp compiler/sbcl/arm64-binop-api.lisp compiler/sbcl/template-tagging.lisp \
           compiler/sbcl/arm64-entry-abi.lisp compiler/sbcl/arm64-unary-abi.lisp compiler/sbcl/arm64-leaf.lisp \
           compiler/sbcl/arm64-coerce.lisp compiler/sbcl/arm64-character.lisp compiler/sbcl/arm64-character-api.lisp \
           compiler/sbcl/arm64-full-call.lisp compiler/sbcl/arm64-full-call-api.lisp compiler/sbcl/ir2-full-call.lisp \
           compiler/sbcl/arm64-nlx.lisp compiler/sbcl/arm64-nlx-api.lisp compiler/sbcl/ir2-nlx.lisp \
           compiler/sbcl/simd-pack.lisp compiler/sbcl/arm64-neon-defs.lisp compiler/sbcl/arm64-neon.lisp compiler/sbcl/arm64-neon-api.lisp compiler/sbcl/arm64-test-branch.lisp \
           compiler/sbcl/arm64-raw-slot.lisp compiler/sbcl/primitive-object-defs.lisp compiler/sbcl/primitive-objects.lisp compiler/sbcl/primitive-object-api.lisp compiler/sbcl/vm-ir2tran.lisp \
           compiler/sbcl/vm-vector.lisp compiler/sbcl/vm-vector-api.lisp \
           compiler/sbcl/vm-allocation.lisp compiler/sbcl/vm-allocation-api.lisp \
           compiler/sbcl/arm64-vector-defs.lisp compiler/sbcl/arm64-vector.lisp compiler/sbcl/arm64-vector-api.lisp \
           compiler/sbcl/gc-table-defs.lisp compiler/sbcl/gc-tables.lisp compiler/sbcl/gc-tables-api.lisp \
           compiler/sbcl/generic-vops.lisp compiler/sbcl/generic-vops-api.lisp \
           compiler/sbcl/layout-id-defs.lisp compiler/sbcl/layout-ids.lisp compiler/sbcl/layout-id-api.lisp \
           compiler/sbcl/arm64-error-defs.lisp compiler/sbcl/arm64-errors.lisp compiler/sbcl/arm64-error-api.lisp \
           compiler/sbcl/arm64-type-defs.lisp compiler/sbcl/arm64-type-templates.lisp compiler/sbcl/vm-array.lisp compiler/sbcl/vm-array-api.lisp compiler/sbcl/type-vop-macros.lisp compiler/sbcl/arm64-types.lisp compiler/sbcl/arm64-integer-tests.lisp compiler/sbcl/arm64-layout.lisp compiler/sbcl/arm64-layout-api.lisp compiler/sbcl/arm64-type-api.lisp \
           compiler/sbcl/arm64-system.lisp compiler/sbcl/arm64-system-defs.lisp compiler/sbcl/arm64-system-api.lisp \
           compiler/sbcl/arm64-memory.lisp compiler/sbcl/arm64-memory-api.lisp compiler/sbcl/store-barrier.lisp compiler/sbcl/ir2-lexical.lisp \
           compiler/sbcl/arm64-intrinsics.lisp compiler/sbcl/arm64-memory-defs.lisp compiler/sbcl/arm64-intrinsic-api.lisp compiler/sbcl/arm64-intrinsic-words.lisp \
           compiler/sbcl/assembly-vop.lisp compiler/sbcl/assembly-vop-api.lisp \
           compiler/sbcl/assembly-registers.lisp compiler/sbcl/arm64-routines.lisp compiler/sbcl/assembler-api.lisp compiler/sbcl/assembler-code.lisp \
           compiler/sbcl/arm64-tls.lisp compiler/sbcl/arm64-tramps.lisp compiler/sbcl/arm64-array-routines.lisp compiler/sbcl/arm64-assem-rtns.lisp compiler/sbcl/arm64-unwind.lisp compiler/sbcl/arm64-assem-file.lisp \
           compiler/sbcl/arm64-list.lisp compiler/sbcl/arm64-list-api.lisp \
           runtime/sbcl/regions.lisp compiler/sbcl/arm64-alloc.lisp compiler/sbcl/arm64-alloc-emit.lisp compiler/sbcl/arm64-alloc-api.lisp \
           compiler/sbcl/arm64-show.lisp compiler/sbcl/arm64-call-out.lisp compiler/sbcl/arm64-call-out-api.lisp compiler/sbcl/arm64-support.lisp \
           compiler/sbcl/alien-api.lisp compiler/sbcl/alien-unparse.lisp \
           compiler/sbcl/alien-record.lisp compiler/sbcl/alien-type.lisp compiler/sbcl/alien-parse.lisp compiler/sbcl/alien-args.lisp compiler/sbcl/alien-convert.lisp compiler/sbcl/arm64-c-call.lisp \
           compiler/sbcl/arm64-c-call-api.lisp compiler/sbcl/arm64-foreign-move.lisp compiler/sbcl/arm64-foreign-vop.lisp \
           compiler/sbcl/arm64-return.lisp compiler/sbcl/arm64-frame.lisp compiler/sbcl/values-tran.lisp \
           compiler/sbcl/stack.lisp compiler/sbcl/stack-stage.lisp compiler/sbcl/dynamic-extent.lisp compiler/sbcl/stack-api.lisp compiler/sbcl/arm64-values.lisp \
           compiler/sbcl/bitops-derive-type.lisp compiler/sbcl/ir1-lambda.lisp compiler/sbcl/integer-interval.lisp compiler/sbcl/ir1-primitive.lisp compiler/sbcl/ir1-required.lisp compiler/sbcl/ir1-set.lisp compiler/sbcl/ir1-convert.lisp compiler/sbcl/ir1-convert-api.lisp \
           compiler/sbcl/copyprop.lisp compiler/sbcl/ir2-opt.lisp compiler/sbcl/component.lisp \
           compiler/sbcl/pack.lisp compiler/sbcl/pack-leaf.lisp compiler/sbcl/pack-saves.lisp compiler/sbcl/pack-greedy.lisp compiler/sbcl/pack-api.lisp \
           compiler/sbcl/life.lisp compiler/sbcl/life-flow.lisp compiler/sbcl/life-save.lisp compiler/sbcl/life-post.lisp compiler/sbcl/life-alias.lisp \
           compiler/sbcl/life-environment.lisp compiler/sbcl/life-api.lisp \
           compiler/sbcl/coerce-operands.lisp \
           compiler/sbcl/represent.lisp compiler/sbcl/tn-prune.lisp compiler/sbcl/boxed-constants.lisp compiler/sbcl/represent-api.lisp \
           compiler/sbcl/return-info.lisp compiler/sbcl/return-api.lisp \
           compiler/sbcl/global-var.lisp compiler/sbcl/global-var-api.lisp \
           compiler/sbcl/gtn.lisp compiler/sbcl/gtn-api.lisp \
           compiler/sbcl/tag-net.lisp compiler/sbcl/select-tagging.lisp compiler/sbcl/tagging-api.lisp \
           compiler/sbcl/dfo.lisp compiler/sbcl/dominators.lisp compiler/sbcl/loop.lisp compiler/sbcl/dfo-api.lisp \
           compiler/sbcl/ir1-flow.lisp compiler/sbcl/ir1-node.lisp compiler/sbcl/ir1-opt.lisp compiler/sbcl/ir1-api.lisp \
           compiler/sbcl/move-costs.lisp compiler/sbcl/tn.lisp compiler/sbcl/emit-vop.lisp compiler/sbcl/ir2-api.lisp \
           compiler/sbcl/arm64-vm.lisp compiler/sbcl/primitive-type.lisp compiler/sbcl/primitive-api.lisp \
           compiler/sbcl/vmdef.lisp compiler/sbcl/vop-existsp.lisp compiler/sbcl/vop-operands.lisp compiler/sbcl/vop-api.lisp \
           compiler/sbcl/packed-info.lisp compiler/sbcl/packed-info-api.lisp compiler/sbcl/early-globaldb.lisp \
           compiler/sbcl/globaldb-forms.lisp compiler/sbcl/globaldb.lisp compiler/sbcl/globaldb-api.lisp \
           compiler/sbcl/parse-body.lisp compiler/sbcl/defbangtype.lisp compiler/sbcl/body-api.lisp \
           compiler/sbcl/cold-init.lisp compiler/sbcl/cold-init-api.lisp compiler/sbcl/load-form.lisp compiler/sbcl/load-form-api.lisp \
           compiler/sbcl/pinned-objects.lisp compiler/sbcl/pinned-objects-api.lisp \
           compiler/sbcl/cross-misc.lisp compiler/sbcl/cross-misc-api.lisp \
           compiler/sbcl/cross-condition.lisp compiler/sbcl/cross-condition-api.lisp \
           compiler/sbcl/cl-specials.lisp compiler/sbcl/macroexpand.lisp compiler/sbcl/show.lisp compiler/sbcl/show-api.lisp \
           compiler/sbcl/primordial.lisp compiler/sbcl/primordial-api.lisp compiler/sbcl/uncross.lisp compiler/sbcl/uncross-api.lisp \
           compiler/sbcl/backq.lisp compiler/sbcl/backq-api.lisp compiler/sbcl/constantp.lisp compiler/sbcl/constantp-api.lisp \
           compiler/sbcl/assembly-trailer.lisp compiler/sbcl/assembly-trailer-api.lisp \
           compiler/sbcl/codegen.lisp compiler/sbcl/codegen-api.lisp \
           compiler/sbcl/section.lisp compiler/sbcl/section-api.lisp compiler/sbcl/arm64-branch.lisp \
           compiler/sbcl/segment.lisp compiler/sbcl/segment-api.lisp \
           compiler/sbcl/assem.lisp compiler/sbcl/assem-api.lisp compiler/sbcl/arm64-emitters.lisp compiler/sbcl/arm64-format.lisp \
           compiler/sbcl/arm64-register.lisp compiler/sbcl/arm64-immediate.lisp compiler/sbcl/arm64-immediate-api.lisp compiler/sbcl/arm64-target-insts.lisp compiler/sbcl/arm64-target-api.lisp \
           compiler/sbcl/early-vm.lisp compiler/sbcl/modarith.lisp compiler/sbcl/cross-modular.lisp compiler/sbcl/modular-api.lisp \
           compiler/sbcl/cross-byte.lisp compiler/sbcl/cross-byte-api.lisp compiler/sbcl/cross-io.lisp compiler/sbcl/cross-io-api.lisp \
           compiler/sbcl/cross-char.lisp compiler/sbcl/characters.lisp compiler/sbcl/character-names.lisp compiler/sbcl/streams.lisp \
           compiler/sbcl/lists.lisp compiler/sbcl/native.lisp compiler/sbcl/unbox.lisp compiler/sbcl/reduction.lisp compiler/sbcl/iteration.lisp compiler/sbcl/periodic.lisp compiler/sbcl/prefix.lisp compiler/sbcl/compiler.lisp compiler/sbcl/arm64-fixup.lisp \
           compiler/sbcl/debug-var-io.lisp compiler/sbcl/debug-api.lisp \
           compiler/sbcl/fasl.lisp compiler/sbcl/numeric-fop.lisp compiler/sbcl/exact-fop.lisp compiler/sbcl/text-fop.lisp compiler/sbcl/fasl-objects.lisp compiler/sbcl/ucd-utf8.lisp \
           compiler/cl-state.lisp compiler/cl-reader.lisp compiler/cl-eval.lisp \
           compiler/cl-control.lisp compiler/cl-functions.lisp compiler/cl-data.lisp compiler/cl-generic.lisp \
           compiler/cl-objects.lisp compiler/sbcl/float.lisp compiler/sbcl/float-trap.lisp \
           runtime/sbcl/lanes.lisp compiler/sbcl/array.lisp compiler/sbcl/packed-array.lisp compiler/sbcl/function-names.lisp \
           compiler/sbcl/specializable-array.lisp compiler/sbcl/specializable-api.lisp \
           compiler/sbcl/vm-type.lisp compiler/sbcl/vm-type-api.lisp \
           compiler/sbcl/type-class.lisp compiler/sbcl/type-class-api.lisp compiler/sbcl/structure-ctor.lisp compiler/sbcl/numeric-type.lisp compiler/sbcl/raw-slots.lisp compiler/sbcl/sharpm.lisp \
           compiler/sbcl/structure-fields.lisp compiler/sbcl/structure-io.lisp compiler/sbcl/structure-storage.lisp compiler/sbcl/instance.lisp compiler/sbcl/structure-api.lisp \
           compiler/sbcl/early-extensions.lisp compiler/sbcl/early-api.lisp compiler/sbcl/float-api.lisp \
           compiler/sbcl/cross-api.lisp compiler/sbcl/bignum-float.lisp compiler/sbcl/cross-float-reader.lisp \
           compiler/sbcl/cross-float.lisp compiler/sbcl/sxhash.lisp compiler/sbcl/hash-api.lisp \
           compiler/sbcl/bit-bash.lisp compiler/sbcl/bit-bash-api.lisp \
           compiler/sbcl/bignum-bits.lisp compiler/sbcl/bignum-api.lisp compiler/sbcl/random-state.lisp compiler/sbcl/bignum-random.lisp compiler/sbcl/target-random.lisp compiler/sbcl/random-api.lisp \
           compiler/sbcl/irrat.lisp compiler/sbcl/complex.lisp compiler/cl-math.lisp \
           compiler/cl-symbols.lisp compiler/cl-sequences.lisp compiler/cl-format.lisp \
           compiler/cl-files.lisp
CL_DRIVER = $(ARM_OUT)/cl-driver
CL_HEAP = compiler/sbcl/arm64.tags runtime/sbcl/objects.lisp runtime/sbcl/regions.lisp runtime/sbcl/pinning.lisp runtime/sbcl/gc.lisp runtime/sbcl/code.lisp runtime/sbcl/lanes.lisp runtime/sbcl/layout.lisp runtime/sbcl/packed.lisp runtime/sbcl/division.lisp
.PHONY: cl-image test-cl-image test-cl-heap ansi-image-report
cl-image: $(ARM_OUT)/lispect-cl
$(CL_DRIVER): $(ARM_OUT)/lispect $(SOURCE) compiler/sbcl/driver.lisp compiler/sbcl/link-runtime.lisp compiler/sbcl/arm-args.lisp bootstrap/native.lisp
	$(ARM_OUT)/lispect run compiler/sbcl/driver.lisp > "$@.lisp"
	$(ARM_OUT)/lispect build --arm64 "$@.lisp" -o "$@"
$(ARM_OUT)/cl-image.lisp: $(ARM_OUT)/lispect $(SOURCE) $(CL_IMAGE) $(DIALECT_RUNTIME) compiler/sbcl/driver.lisp
	$(ARM_OUT)/lispect run compiler/sbcl/driver.lisp --image $(CL_IMAGE) > "$@.tmp"
	mv "$@.tmp" "$@"
$(ARM_OUT)/lispect-cl: $(CL_DRIVER) $(ARM_OUT)/cl-image.lisp $(CL_HEAP) $(wildcard runtime/*.lisp)
	@set -eu; work=$$(mktemp -d "$(ARM_OUT)/cl-build.XXXXXXXX"); \
	trap 'rm -rf "$$work"' EXIT; \
	"$(CL_DRIVER)" build "$$work" "$(ARM_OUT)/cl-image.lisp"; \
	codesign --verify --strict "$$work/first"; mv "$$work/first" "$@"
test-cl-heap: $(CL_DRIVER) $(CL_HEAP) tests/cl-heap.lisp
	@set -eu; work=$$(mktemp -d "$(ARM_OUT)/cl-heap.XXXXXXXX"); \
	trap 'rm -rf "$$work"' EXIT; \
	"$(CL_DRIVER)" build "$$work" tests/cl-heap.lisp; \
	"$$work/first"; LISPECT_GC_STRESS=1 "$$work/first"
test-cl-image: cl-image test-cl-heap
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/unreadable-object.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/load-macro-order.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/load-macrolet-order.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/reader-comment-callback.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/reader-prefix.cl
	sh tests/cl-image/restart-fasl.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-adapter.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-source.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-read.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-advance.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/xc-workers.sh "$(abspath $(ARM_OUT))/lispect-cl"
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/handler-case-values.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/lexical-block.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/hash-identity-gc.cl
	sh tests/cl-image/retry-loads.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/work-session.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/static-capacity.sh "$(abspath $(CL_DRIVER))" "$(abspath $(ARM_OUT))/lispect" "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/private-depth.sh "$(abspath $(CL_DRIVER))" "$(abspath $(ARM_OUT))/lispect"
	$(ARM_OUT)/lispect run tests/cl-image.lisp "$(abspath $(ARM_OUT))/lispect-cl"
	LISPECT_CL_SMALL_HEAP=1 $(ARM_OUT)/lispect-cl --require-true tests/cl-image/native.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/native-reductions.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/native-iteration.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/native-double.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/native-periodic.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/native-prefix.cl
	$(ARM_OUT)/lispect-cl --sbcl-source-host --require-true tests/cl-image/arm64-source-host.cl
	LISPECT_CL_SMALL_HEAP=1 $(ARM_OUT)/lispect-cl --sbcl-source-host --require-true tests/cl-image/host-dispatch.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/reader-circle.cl
	sh tests/cl-image/reader-case.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/read-preserving-whitespace.sh "$(abspath $(ARM_OUT))/lispect-cl"
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/xc-reader-list.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/xc-array-default.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/xc-array-package.cl
	$(ARM_OUT)/lispect-cl tests/cl-image/assembly-unit-type.cl | cmp tests/cl-image/assembly-unit-type.expected -
	$(ARM_OUT)/lispect-cl tests/cl-image/pprint-format-fixed.cl | cmp tests/cl-image/pprint-format-fixed.expected -
	sh tests/cl-image/stream-flush.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/binary-position.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/arm64-file-input.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/character-input-position.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/octet-validation.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/runtime-indexed-load.sh "$(abspath $(CL_DRIVER))"
	sh tests/cl-image/runtime-state-access.sh "$(abspath $(CL_DRIVER))"
	sh tests/cl-image/runtime-triple-store.sh "$(abspath $(CL_DRIVER))"
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/compilation-unit.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/get-setf-expansion.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/copy-structure.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/global-symbol-macro.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/compiled-quantifiers.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/the-place.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/check-type.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/cross-byte-place.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/printer-bounds.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/print-object.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/fresh-line.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/simple-condition-fields.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/warning-designator.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/error-designator.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/inherited-simple-condition.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/reduce-key.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/replace-ranges.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/loop-with-type.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/structure-root.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/structure-class-instance.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/delete-if.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/duplicates.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/signum.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/deftype.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/rational-range.cl
	sh tests/cl-image/reduce-timestamp.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/ucd-output-pages.sh "$(abspath $(ARM_OUT))/lispect-cl"
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/ucd-flood.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/ucd-decomp.cl
	$(ARM_OUT)/lispect-cl '--eval=(defparameter *decomp-element-type* (quote (unsigned-byte 24)))' --require-true tests/cl-image/ucd-decomp.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/ucd-age.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/sbcl-cross-early-struct.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/structure-readonly.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/restart-case.cl
	sh tests/cl-image/build-root.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/stream-element-alias.sh "$(abspath $(ARM_OUT))/lispect-cl"
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/string-to-octets.cl
	sh tests/cl-image/pprint-output.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-persistence.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-structure.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-xc-float.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-layout.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-late-layout.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-special.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-xc-complex.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-closure.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-graph-scale.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/fasl-top-level-scope.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/ucd-normalize.sh "$(abspath $(ARM_OUT))/lispect-cl"
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/ucd-property.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/ucd-split.cl
	sh tests/cl-image/step-limit.sh "$(abspath $(ARM_OUT))/lispect-cl"
ansi-image-report: cl-image
	cd "$(ANSI_ROOT)" && "$(abspath $(ARM_OUT))/lispect-cl" --continue-load --require-true doit.lsp

# SBCL sources are needed only for regeneration and for the differential
# tests. A normal image build uses the checked-in Lispect translation.
SBCL_SOURCE ?= target/sbcl-port/sbcl
SBCL_WORK ?= target/sbcl-port
# A single upstream Unicode generation form exceeded the 100M default.
SBCL_HOST_STEP_LIMIT ?= 1000000000
SBCL_TOOL = $(ARM_OUT)/lispect-sbcl
SBCL_TRANSLATION = compiler/sbcl/generated.lisp
.PHONY: sbcl-port sync-sbcl-port check-sbcl-port test-sbcl-port benchmark-sbcl-port
sbcl-port: cl-image $(SBCL_TOOL)
$(SBCL_TOOL): $(ARM_OUT)/lispect $(SOURCE) compiler/emacs-core.lisp compiler/sbcl/arm64-emitter-port.lisp compiler/sbcl/arm64-type-port.lisp compiler/sbcl/arm64-error-port.lisp compiler/sbcl/layout-id-port.lisp compiler/sbcl/primitive-object-port.lisp compiler/sbcl/array-port.lisp compiler/sbcl/late-objdef-port.lisp compiler/sbcl/convert.lisp compiler/sbcl/unicode.lisp compiler/sbcl/program.lisp compiler/sbcl/unbox.lisp
	sed '$$d' $(SOURCE) > $(ARM_OUT)/sbcl-convert.lisp
	sed '/^(defun cc-rank /,$$d' compiler/emacs-core.lisp >> $(ARM_OUT)/sbcl-convert.lisp
	cat compiler/sbcl/unicode.lisp compiler/sbcl/program.lisp compiler/sbcl/unbox.lisp compiler/sbcl/arm64-emitter-port.lisp compiler/sbcl/arm64-type-port.lisp compiler/sbcl/arm64-error-port.lisp compiler/sbcl/layout-id-port.lisp compiler/sbcl/primitive-object-port.lisp compiler/sbcl/array-port.lisp compiler/sbcl/late-objdef-port.lisp compiler/sbcl/convert.lisp >> $(ARM_OUT)/sbcl-convert.lisp
	$(ARM_OUT)/lispect build --arm64 $(ARM_OUT)/sbcl-convert.lisp -o $@

# Generate into the build directory and publish only a checked translation.
.PHONY: generate-sbcl-port
generate-sbcl-port: $(SBCL_TOOL) $(CL_DRIVER)
	cd "$(SBCL_SOURCE)" && shasum -a 256 -c "$(CURDIR)/compiler/sbcl/inputs.sha256"
	mkdir -p "$(SBCL_WORK)"
	$(SBCL_TOOL) --tags "$(abspath $(SBCL_SOURCE))/src" > "$(SBCL_WORK)/arm64.tags"
	$(SBCL_TOOL) "$(abspath $(SBCL_SOURCE))/src" > "$(SBCL_WORK)/generated.lisp"
	$(ARM_OUT)/lispect run compiler/sbcl/driver.lisp --image $(subst $(SBCL_TRANSLATION),$(SBCL_WORK)/generated.lisp,$(CL_IMAGE)) > "$(SBCL_WORK)/validation.lisp"
	$(CL_DRIVER) words "$(SBCL_WORK)/validation.lisp" > /dev/null
sync-sbcl-port: generate-sbcl-port
	cp "$(SBCL_WORK)/arm64.tags" compiler/sbcl/arm64.tags
	cp "$(SBCL_WORK)/generated.lisp" $(SBCL_TRANSLATION)
check-sbcl-port: generate-sbcl-port
	cmp "$(SBCL_WORK)/arm64.tags" compiler/sbcl/arm64.tags
	cmp "$(SBCL_WORK)/generated.lisp" $(SBCL_TRANSLATION)
test-sbcl-port: test-cl-image check-sbcl-port test-sbcl-fasl-object-table
	cat compiler/sbcl/fasl.lisp tests/sbcl-fasl-codec.lisp > "$(SBCL_WORK)/fasl-codec.lisp"
	$(ARM_OUT)/lispect run "$(SBCL_WORK)/fasl-codec.lisp" > "$(SBCL_WORK)/fasl-codec.actual"
	sbcl --noinform --no-userinit --no-sysinit --non-interactive --load tests/sbcl-fasl-codec.cl > "$(SBCL_WORK)/fasl-codec.expected"
	cmp "$(SBCL_WORK)/fasl-codec.expected" "$(SBCL_WORK)/fasl-codec.actual"
	sbcl --noinform --no-userinit --no-sysinit --non-interactive --eval '(setq *print-pretty* nil)' --load tests/sbcl-port.cl > "$(SBCL_WORK)/expected.txt"
	$(ARM_OUT)/lispect-cl tests/sbcl-port.cl > "$(SBCL_WORK)/actual.txt"
	cmp "$(SBCL_WORK)/expected.txt" "$(SBCL_WORK)/actual.txt"
	$(ARM_OUT)/lispect run tests/sbcl-port.lisp "$(abspath $(SBCL_TOOL))" "$(abspath $(SBCL_SOURCE))/src" "$(abspath $(ARM_OUT))/lispect-cl"
.PHONY: test-sbcl-fasl-object-table
test-sbcl-fasl-object-table: cl-image
	@set -eu; work=$$(mktemp -d "$(abspath $(ARM_OUT))/fasl-table.XXXXXXXX"); \
	trap 'rm -rf "$$work"' EXIT; \
	sed '/^(cp-main)$$/d' "$(ARM_OUT)/cl-image.lisp" > "$$work/test.lisp"; \
	cat tests/sbcl-fasl-objects.lisp >> "$$work/test.lisp"; \
	"$(CL_DRIVER)" build "$$work" "$$work/test.lisp"; \
	"$$work/first" write "$$work"; "$$work/first" read "$$work"

.PHONY: port-sbcl-ucd-source
port-sbcl-ucd-source: $(ARM_OUT)/lispect
	mkdir -p "$(SBCL_WORK)/ucd-port/tools-for-build" "$(SBCL_WORK)/ucd-port/output/ucd"
	cp -R "$(SBCL_SOURCE)/tools-for-build/." "$(SBCL_WORK)/ucd-port/tools-for-build/"
	$(ARM_OUT)/lispect run compiler/sbcl/ucd-port.lisp "$(abspath $(SBCL_SOURCE))/tools-for-build/ucd.lisp" > "$(SBCL_WORK)/ucd-port/tools-for-build/ucd.lisp.tmp"
	mv "$(SBCL_WORK)/ucd-port/tools-for-build/ucd.lisp.tmp" "$(SBCL_WORK)/ucd-port/tools-for-build/ucd.lisp"

.PHONY: port-sbcl-cold-reader-source
port-sbcl-cold-reader-source: $(ARM_OUT)/lispect
	mkdir -p "$(SBCL_WORK)/cold-reader-port/src/cold"
	$(ARM_OUT)/lispect run compiler/sbcl/cold-reader-port.lisp "$(abspath $(SBCL_SOURCE))/src/cold/shebang.lisp" > "$(SBCL_WORK)/cold-reader-port/src/cold/shebang.lisp.tmp"
	mv "$(SBCL_WORK)/cold-reader-port/src/cold/shebang.lisp.tmp" "$(SBCL_WORK)/cold-reader-port/src/cold/shebang.lisp"

.PHONY: sbcl-program
SBCL_PROGRAM ?= $(SBCL_WORK)/suite.cl
SBCL_APP ?= $(SBCL_WORK)/suite
$(SBCL_WORK)/suite.cl: bench/sbcl/workloads.cl bench/sbcl/entry.cl
	mkdir -p "$(SBCL_WORK)"
	cat $^ > "$@"

sbcl-program: sbcl-port $(SBCL_PROGRAM)
	@test "$(abspath $(SBCL_PROGRAM))" != "$(abspath $(SBCL_APP))"
	@set -eu; mkdir -p "$(SBCL_WORK)"; \
	work=$$(mktemp -d "$(SBCL_WORK)/compiled.XXXXXXXX"); \
	trap 'rm -rf "$$work"' EXIT; \
	$(SBCL_TOOL) --program $(ARM_OUT)/cl-image.lisp "$(SBCL_PROGRAM)" > "$$work/compiled.lisp"; \
	$(CL_DRIVER) build "$$work" "$$work/compiled.lisp"; \
	mv "$$work/first" "$(SBCL_APP)"

# A private timing build extends the service table only in the test driver.
# The timed regions in both runtimes contain only calls and checksum adds.
benchmark-sbcl-port: sbcl-port
	@set -eu; mkdir -p "$(SBCL_WORK)"; \
	work=$$(mktemp -d "$(abspath $(SBCL_WORK))/timer.XXXXXXXX"); \
	$(ARM_OUT)/lispect run compiler/sbcl/driver.lisp --timer > "$$work/driver.lisp"; \
	$(ARM_OUT)/lispect build --arm64 "$$work/driver.lisp" -o "$$work/driver"; \
	cat bench/sbcl/workloads.cl bench/sbcl/calls.cl > "$$work/jobs.cl"; \
	$(SBCL_TOOL) --library $(ARM_OUT)/cl-image.lisp "$$work/jobs.cl" > "$$work/jobs.lisp"; \
	cat bench/sbcl/steady.lisp >> "$$work/jobs.lisp"; \
	"$$work/driver" build "$$work" "$$work/jobs.lisp"; \
	sbcl --noinform --no-sysinit --no-userinit --non-interactive \
	  --eval '(multiple-value-bind (file warnings fail) (compile-file "bench/sbcl/workloads.cl" :output-file (second sb-ext:*posix-argv*)) (declare (ignore warnings)) (assert (and file (not fail))))' \
	  --end-toplevel-options "$$work/suite.fasl" >"$$work/compile.log"; \
	printf 'workload\tengine\ttrial\trepetitions\telapsed_ns\tchecksum\n' > "$$work/times.tsv"; \
	sbcl --noinform --no-sysinit --no-userinit --non-interactive \
	  --load "$$work/suite.fasl" --load bench/sbcl/steady.cl >>"$$work/times.tsv"; \
	"$$work/first" aot >>"$$work/times.tsv"; \
	"$$work/first" image >>"$$work/times.tsv"; \
	$(ARM_OUT)/lispect run bench/sbcl/compare.lisp "$$work/times.tsv"; \
	cp "$$work/times.tsv" "$(SBCL_WORK)/times.tsv"

.PHONY: check-validation-source sync-validation
check-kernel: check-validation-source
check-validation-source:
	mkdir -p $(OUT)/proof
	sed -n '/^; BEGIN VALIDATION$$/,/^; END VALIDATION$$/p' $(SOURCE) > $(OUT)/proof/validation.lisp
	cmp compiler/validation.lisp $(OUT)/proof/validation.lisp

sync-validation:
	mkdir -p $(OUT)/proof
	sed '/^; BEGIN VALIDATION$$/,$$d' $(SOURCE) > $(OUT)/proof/with-validation.lisp
	cat compiler/validation.lisp >> $(OUT)/proof/with-validation.lisp
	sed '1,/^; END VALIDATION$$/d' $(SOURCE) >> $(OUT)/proof/with-validation.lisp
	cp $(OUT)/proof/with-validation.lisp $(SOURCE)

.PHONY: test-validation-tools
test-validation-tools: arm64
	python3 tests/validation_tools.py "$(ARM_OUT)/lispect"
	python3 -B tests/groonga-report.py
	python3 -B tests/optimizer-selection.py
	python3 -B tests/optimizer-proposals.py "$(ARM_OUT)/lispect"
	@set -eu; dest=$$(mktemp -d "$(abspath $(ARM_OUT))/mask.XXXXXXXX"); \
	trap 'rm -f "$$dest/check"; rmdir "$$dest"' EXIT; \
	clang++ -std=c++20 -O2 -Icompiler tests/attention-mask.cpp -o "$$dest/check"; \
	"$$dest/check"

# Focused checks for the pinned SBCL sources. No ANSI suite runs here.
.PHONY: sbcl-port-map check-sbcl-map test-sbcl-early test-sbcl-host test-sbcl-views bootstrap-sbcl
SBCL_REV = deb779f4c2a8997a4d7aae4882e95cb90a718215
SBCL_ARM64_TREE ?= $(SBCL_WORK)/configured
SBCL_ARM64_IMAGE ?= $(abspath $(ARM_OUT)/lispect-cl)
SBCL_ARM64_HOST_INPUTS ?=
.PHONY: sbcl-arm64-order
# Use the existing executable and the configured tree. This rule must
# never depend on the image build or on make-config.
sbcl-arm64-order:
	@/bin/zsh -f tools/sbcl-arm64-plan.sh "$(abspath $(SBCL_WORK))" "$(SBCL_ARM64_TREE)" \
	  "$(abspath $(SBCL_ARM64_IMAGE))" "$(abspath $(ARM_OUT))/lispect" "$(SBCL_ARM64_HOST_INPUTS)" "$(SOURCE)" $(CL_IMAGE)
.PHONY: sbcl-arm64-receipts
# SBCL_ARM64_LOGS is an ordered sequence of image SHA-256 and log path pairs.
sbcl-arm64-receipts:
	@set -eu; test -n "$(SBCL_ARM64_LOGS)"; \
	work=$$(mktemp -d "$(abspath $(SBCL_WORK))/receipts.XXXXXXXX"); \
	awk '/^\(defun /{keep=($$2 ~ /^(read-all|read-one|read-at|string-end|read-string|read-el-code|read-el-vector|read-many|fail|delimiter|unescape|skip|scan|move|iv-num|cat3|pos|begins|require|one|two|get|put|peek|progn0|add|missing|found|lookup|lookup-before|each|split-lines|demand|reject)$$/)} keep' $(SOURCE) > "$$work/receipts.lisp"; \
	cat compiler/sbcl/arm64-receipts.lisp >> "$$work/receipts.lisp"; \
	"$(ARM_OUT)/lispect" run "$$work/receipts.lisp" "$(SBCL_WORK)/arm64-stems.lisp-expr" $(SBCL_ARM64_LOGS) > "$$work/results.tsv"; \
	mv "$$work/results.tsv" "$(SBCL_WORK)/arm64-receipts.tsv"
.PHONY: benchmark-sbcl-arm64-read
benchmark-sbcl-arm64-read: $(CL_DRIVER) $(ARM_OUT)/cl-image.lisp
	@set -eu; work=$$(mktemp -d "$(abspath $(ARM_OUT))/arm64-read.XXXXXXXX"); \
	trap 'rm -rf "$$work"' EXIT; \
	sed '/^(cp-main)$$/d' "$(ARM_OUT)/cl-image.lisp" > "$$work/bench.lisp"; \
	cat bench/sbcl/arm64-read.lisp >> "$$work/bench.lisp"; \
	"$(CL_DRIVER)" build "$$work" "$$work/bench.lisp"; \
	dir="$(SBCL_ARM64_TREE)/obj/from-host/src/compiler"; \
	"$$work/first" "$$dir/main.lpc" "$$dir/debug.lpc" "$$dir/arm64/arith.lpc"
.PHONY: sbcl-arm64-refresh
# Inspect only the configured host jobs. Never link or overwrite cached code.
sbcl-arm64-refresh:
	@/bin/zsh -f tools/sbcl-refresh.zsh "$(SBCL_WORK)" "$(SBCL_ARM64_TREE)" "$(abspath $(ARM_OUT))/lispect"
.PHONY: sbcl-arm64-group
# Use an isolated checkpoint copy. The upstream math journal is writable.
sbcl-arm64-group:
	@test -n "$(SBCL_ARM64_PREFIX)" && test -n "$(SBCL_ARM64_END)"
	sh tools/sbcl-direct.sh "$(SBCL_ARM64_TREE)" "$(SBCL_ARM64_IMAGE)" "$(abspath $(ARM_OUT))/lispect" "$(SBCL_ARM64_PREFIX)" "$(SBCL_ARM64_END)" "$(SBCL_ARM64_MODE)" "$(SBCL_ARM64_RECHECK)"

.PHONY: sbcl-arm64-environment
sbcl-arm64-environment:
	@set -eu; output=$$(mktemp "$(SBCL_WORK)/environment.XXXXXXXX"); \
	sh tools/sbcl-direct.sh "$(SBCL_SOURCE)" "$(abspath $(ARM_OUT))/lispect" "$(abspath $(ARM_OUT))/lispect" environment 0 > "$$output"; \
	mv "$$output" compiler/sbcl/direct-environment.lisp
.PHONY: sbcl-arm64-numeric
sbcl-arm64-numeric:
	@set -eu; output=$$(mktemp "$(SBCL_WORK)/numeric.XXXXXXXX"); \
	sh tools/sbcl-direct.sh "$(SBCL_SOURCE)" "$(abspath $(ARM_OUT))/lispect" "$(abspath $(ARM_OUT))/lispect" numeric 0 > "$$output"; \
	mv "$$output" compiler/sbcl/direct-number.lisp
.PHONY: sbcl-arm64-calendar
sbcl-arm64-calendar:
	@set -eu; output=$$(mktemp "$(SBCL_WORK)/calendar.XXXXXXXX"); \
	sh tools/sbcl-direct.sh "$(SBCL_SOURCE)" "$(abspath $(ARM_OUT))/lispect" "$(abspath $(ARM_OUT))/lispect" calendar 0 > "$$output"; \
	mv "$$output" compiler/sbcl/direct-time.lisp
.PHONY: sbcl-arm64-printer
sbcl-arm64-printer:
	@set -eu; output=$$(mktemp "$(SBCL_WORK)/printer.XXXXXXXX"); \
	sh tools/sbcl-direct.sh "$(SBCL_SOURCE)" "$(abspath $(ARM_OUT))/lispect" "$(abspath $(ARM_OUT))/lispect" printer 0 > "$$output"; \
	mv "$$output" compiler/sbcl/direct-printer.lisp
sbcl-port-map: $(ARM_OUT)/lispect
	@set -eu; mkdir -p "$(SBCL_WORK)"; \
	sed '$$d' $(SOURCE) > "$(SBCL_WORK)/inventory.lisp"; \
	cat compiler/sbcl/inventory.lisp >> "$(SBCL_WORK)/inventory.lisp"; \
	$(ARM_OUT)/lispect run "$(SBCL_WORK)/inventory.lisp" "$(SBCL_SOURCE)" compiler/sbcl/ports.lisp-expr > "$(SBCL_WORK)/port-map.tmp"; \
	mv "$(SBCL_WORK)/port-map.tmp" "$(SBCL_WORK)/port-map.tsv"
check-sbcl-map: sbcl-port-map
	cmp docs/sbcl-port-map.tsv "$(SBCL_WORK)/port-map.tsv"
	cmp compiler/sbcl/COPYING "$(SBCL_SOURCE)/COPYING"
	cmp compiler/sbcl/CREDITS "$(SBCL_SOURCE)/CREDITS"
# Function tests use the existing executable. Keep both compiler and
# image build rules out of the prerequisite graph.
SBCL_COMPONENT_HELPERS = $(addprefix compiler/sbcl/,$(addsuffix .lisp,\
  component arm64-layout-api vm-array-api arm64-type-api arm64-test-branch arm64-neon-api code-fixups-api arm64-intrinsic-api arm64-call-out arm64-alloc arm64-full-call-api ir2-full-call ir2-nlx arm64-nlx-api alien-convert arm64-call-out-api arm64-c-call-api arm64-foreign-vop entry-api ltn-block ir2-flow-api ir2-api gtn-api return-api codegen-api \
  ir2tran-api ir2-branch-api ir2-block ir2-template-api constant-tn-api ir1-namespace-api arg-location-api pack-api \
  represent-api section-api segment-api assembly-trailer-api assem-api vmdef bignum-api arm64-immediate \
  lists primordial host tagging-api ir1-api vop-operands stack-api ir1-convert-api ir1-functional-api dfo-api debug-dump-api arm64-leaf fasl-group-api packed-array))
SBCL_COMPONENT_UNITS = $(addprefix compiler/sbcl/,$(addsuffix .lisp,\
  tn alien-args alien-record arm64-c-call arm64-call-out vop-existsp ir1-flow ir1-node ir1-opt ir1-functional ir1-namespace gtn \
  ltn dfo dominators loop control block-walk ir2-flow ir2-opt \
  ir2tran ir2-lexical ir2-template copyprop store-barrier represent tn-prune boxed-constants constant-tn life \
  life-flow life-save life-post life-alias life-environment pack pack-leaf pack-saves pack-greedy sset emit-vop \
  return-info entry codegen arm64-register arm64-move arm64-foreign-move static-syms sc-offset arg-location \
  ir2-branch arm64-entry arm64-full-call arm64-branch arm64-vop assem segment section assembly-trailer \
  tag-net select-tagging stack stack-stage dynamic-extent arm64-inline arm64-constant arm64-values arm64-return arm64-frame values-tran arm64-coerce coerce-operands code-fixups \
  code-fop code-stack genesis-code core-code fasl-header assembler-code dump-literal dump-code dump-component debug-dump debug-fun \
  simd-pack vm-array type-vop-macros arm64-type-templates arm64-type-defs arm64-types arm64-layout arm64-integer-tests arm64-neon-defs arm64-neon arm64-entry-abi arm64-unary-abi parse-body ir1-required ir1-set ir1-lambda ir1-convert fop-symbols fop-stack load-code))

SBCL_UNIT_CASES = allocation-region fields words cast arithmetic glue irrat complex magnitude \
                  ratio traps mask constructors rounding fit early bignum \
                  frint sxhash crosshash string-hash reader cross-reader cross-arithmetic cross-sqrt \
                  journal cross-round memo list type-fold type-macros names tree array array-types array-storage array-interval \
                  packed-lanes packed-integers packed-floats packed-fill fop-floats fop-vector fop-tags fop-record \
                  fixup-locs debug-string debug-macros arm64-branch arm64-fields fop-integer fop-rational fop-text fop-roundtrip fop-class synonym-stream restart-owners \
                  xc-octets xc-registry structure-ctor raw-layout raw-slots numeric-type sharp-reader \
                  random-state random-layout random-integer random-float cross-byte bignum-bits bit-bash cross-modular cross-io early-vm \
                  backq constantp primordial uncross show macroexpand cross-condition cross-misc cold-init load-form \
                  parse-body defbangtype packed-info globaldb info-store globaldb-forms arm64-immediate \
                  arm64-vm arm64-c-call neon gc-tables pinning pin-transport arm64-vector target-insts arm64-errors layout-ids type-predicates primitive-type vop-existsp backend policy vop-operands tn ir2-block ref-ordering operand-parse meta-vmdef load-costs vop-records sset arm64-register assem arm64-format arm64-vop fun-info segment section label-branch codegen assembly-trailer ir1-flow ir1-node ir2-flow ir1-namespace static-syms constant-tn arg-location arm64-move ir2tran ir2-template ir2-call ltn-select dfo ir1-functional tag-net select-tagging gtn return-info block-walk ir2-branch entry arm64-entry entry-segment ir1-accessors structure-accessors print-vector represent life pack pack-vop copyprop ir2-opt component ir1-lambda ir1-convert global-var stack arm64-values arm64-constant arm64-return char-vop coerce-operands code-fixups code-fop code-stack fasl-header fop-stack literal-group debug-dump dump-code
SBCL_UNIT_TESTS = $(addprefix test-sbcl-unit-,$(SBCL_UNIT_CASES)) test-sbcl-unit-finite
.PHONY: $(SBCL_UNIT_TESTS) test-sbcl-float-functions
test-sbcl-float-functions: test-sbcl-unit-finite
$(SBCL_UNIT_TESTS): test-sbcl-unit-%:
	@set -eu; test -x "$(ARM_OUT)/lispect"; \
	probe=$$(mktemp "$(ARM_OUT)/sbcl-unit.XXXXXXXX"); \
	trap 'rm -f "$$probe"' EXIT; \
	awk 'FILENAME ~ /helpers[.]txt$$/ {for(i=1;i<=NF;i++) want[$$i]=1; next} /^\(defun / {keep=($$2 in want)} keep' \
	  tests/sbcl-unit/helpers.txt $(if $(filter arm64-c-call,$*),tests/sbcl-unit/arm64-c-call-helpers.txt tests/sbcl-unit/modular-helpers.txt compiler/cl-symbols.lisp compiler/sbcl/bignum-api.lisp compiler/sbcl/arm64-move.lisp compiler/sbcl/ir1-opt.lisp compiler/sbcl/tn.lisp) $(if $(filter fop-roundtrip fop-class,$*),tests/sbcl-unit/fop-helpers.txt) $(if $(filter fop-class,$*),tests/sbcl-unit/fop-class-helpers.txt) $(if $(filter synonym-stream,$*),tests/sbcl-unit/synonym-stream-helpers.txt compiler/sbcl/streams.lisp) $(if $(filter restart-owners,$*),tests/sbcl-unit/restart-owners-helpers.txt compiler/cl-symbols.lisp compiler/cl-control.lisp) \
	  $(if $(filter raw-slots,$*),tests/sbcl-unit/raw-helpers.txt) $(if $(filter sharp-reader,$*),tests/sbcl-unit/sharp-helpers.txt) \
	  $(if $(filter random-layout,$*),tests/sbcl-unit/random-helpers.txt compiler/sbcl/random-api.lisp compiler/sbcl/packed-array.lisp compiler/sbcl/structure-storage.lisp compiler/sbcl/structure-fields.lisp) \
	  $(if $(filter cross-modular cross-condition packed-info globaldb info-store arm64-vm primitive-type backend policy vop-records label-branch,$*),tests/sbcl-unit/modular-helpers.txt compiler/sbcl/cross-char.lisp) \
	  $(if $(filter stack,$*),tests/sbcl-unit/stack-helpers.txt compiler/sbcl/select-tagging.lisp compiler/sbcl/ir1-functional.lisp compiler/sbcl/block-walk.lisp compiler/sbcl/ir2-api.lisp compiler/sbcl/vmdef.lisp compiler/sbcl/control.lisp compiler/sbcl/ir1-lambda.lisp compiler/sbcl/ltn.lisp) \
	  $(if $(filter char-vop,$*),tests/sbcl-unit/char-vop-helpers.txt compiler/sbcl/ir2-branch.lisp compiler/sbcl/arm64-intrinsic-words.lisp compiler/sbcl/arm64-assem-rtns.lisp compiler/sbcl/arm64-tls.lisp compiler/sbcl/arm64-return.lisp compiler/sbcl/arm64-values.lisp compiler/sbcl/arm64-unwind.lisp) \
	  $(if $(filter arm64-return,$*),tests/sbcl-unit/return-words-helpers.txt compiler/sbcl/arm64-call-out.lisp compiler/sbcl/arm64-alloc.lisp compiler/sbcl/arm64-branch.lisp compiler/sbcl/arm64-immediate.lisp) \
	  $(if $(filter arm64-values arm64-return,$*),tests/sbcl-unit/arm64-values-helpers.txt compiler/sbcl/ir2-branch.lisp compiler/sbcl/ir2tran.lisp compiler/sbcl/ir1-opt.lisp) \
	  $(if $(filter ir1-lambda,$*),tests/sbcl-unit/ir1-lambda-helpers.txt compiler/sbcl/return-info.lisp) \
	  $(if $(filter ir1-convert,$*),tests/sbcl-unit/macro-helpers.txt tests/sbcl-unit/ir1-convert-helpers.txt compiler/sbcl/gtn.lisp compiler/sbcl/entry.lisp compiler/sbcl/ir1-convert-api.lisp compiler/sbcl/ir1-functional-api.lisp compiler/sbcl/ir1-api.lisp compiler/sbcl/dfo-api.lisp compiler/sbcl/return-info.lisp compiler/sbcl/ir1-namespace-api.lisp compiler/sbcl/global-var-api.lisp compiler/sbcl/values-tran.lisp compiler/sbcl/ir2-flow-api.lisp) \
	  $(if $(filter debug-dump,$*),tests/sbcl-unit/sharp-helpers.txt tests/sbcl-unit/misc-helpers.txt tests/sbcl-unit/ir1-helpers.txt tests/sbcl-unit/debug-dump-helpers.txt compiler/cl-symbols.lisp) \
	  $(if $(filter dump-code,$*),tests/sbcl-unit/raw-helpers.txt tests/sbcl-unit/sharp-helpers.txt tests/sbcl-unit/dump-code-helpers.txt tests/sbcl-unit/return-words-helpers.txt compiler/cl-symbols.lisp compiler/sbcl/ir1-opt.lisp compiler/sbcl/debug-dump.lisp compiler/sbcl/ir2-branch.lisp compiler/sbcl/arm64-branch.lisp compiler/sbcl/arm64-immediate.lisp) \
	  $(if $(filter fasl-header fop-stack literal-group,$*),tests/sbcl-unit/sharp-helpers.txt tests/sbcl-unit/misc-helpers.txt) \
	  $(if $(filter literal-group,$*),tests/sbcl-unit/literal-group-helpers.txt compiler/cl-symbols.lisp) \
	  $(if $(filter component,$*),tests/sbcl-unit/macro-helpers.txt tests/sbcl-unit/ir1-helpers.txt tests/sbcl-unit/raw-helpers.txt tests/sbcl-unit/component-helpers.txt $(SBCL_COMPONENT_HELPERS) compiler/cl-symbols.lisp) \
	  $(if $(filter life pack pack-vop,$*),tests/sbcl-unit/life-helpers.txt $(if $(filter pack pack-vop,$*),tests/sbcl-unit/pack-helpers.txt compiler/sbcl/ir2tran.lisp) compiler/sbcl/life-environment.lisp compiler/sbcl/ir1-functional.lisp compiler/sbcl/control.lisp compiler/sbcl/ir2-flow.lisp compiler/sbcl/ir2-api.lisp compiler/sbcl/vmdef.lisp) \
	  $(if $(filter copyprop,$*),tests/sbcl-unit/copyprop-helpers.txt compiler/sbcl/block-walk.lisp compiler/sbcl/ir2-api.lisp compiler/sbcl/vmdef.lisp) \
	  $(if $(filter ir2-opt coerce-operands,$*),tests/sbcl-unit/ir2-opt-helpers.txt compiler/sbcl/pack.lisp) \
	  $(if $(filter print-vector,$*),tests/sbcl-unit/print-vector-helpers.txt) $(if $(filter gtn,$*),tests/sbcl-unit/gtn-helpers.txt compiler/sbcl/global-var.lisp) \
	  $(if $(filter structure-accessors,$*),tests/sbcl-unit/structure-accessors-helpers.txt) \
	  $(if $(filter ir1-accessors,$*),tests/sbcl-unit/macro-helpers.txt tests/sbcl-unit/ir1-accessors-helpers.txt compiler/sbcl/ir1-api.lisp compiler/sbcl/vmdef.lisp compiler/sbcl/cross-misc-api.lisp) \
	  $(if $(filter entry-segment,$*),tests/sbcl-unit/raw-helpers.txt tests/sbcl-unit/macro-helpers.txt tests/sbcl-unit/entry-segment-helpers.txt compiler/sbcl/arm64-full-call-api.lisp compiler/sbcl/constant-tn-api.lisp compiler/sbcl/arm64-values.lisp compiler/sbcl/sc-offset.lisp compiler/sbcl/arg-location.lisp compiler/sbcl/arm64-list.lisp compiler/sbcl/arm64-coerce.lisp compiler/sbcl/static-syms.lisp compiler/sbcl/arm64-call-out-api.lisp compiler/sbcl/arm64-move.lisp compiler/sbcl/arm64-return.lisp compiler/sbcl/ir1-opt.lisp compiler/sbcl/segment-api.lisp compiler/sbcl/assem-api.lisp compiler/sbcl/section-api.lisp compiler/sbcl/entry-api.lisp compiler/sbcl/ir2-branch-api.lisp compiler/sbcl/assembly-trailer-api.lisp compiler/sbcl/ir2-branch.lisp compiler/sbcl/bignum-api.lisp compiler/sbcl/lists.lisp compiler/sbcl/primordial.lisp compiler/sbcl/arm64-immediate.lisp compiler/sbcl/pack-greedy.lisp compiler/sbcl/code-fixups-api.lisp) \
	  $(if $(filter entry,$*),tests/sbcl-unit/entry-helpers.txt compiler/sbcl/return-info.lisp) \
	  $(if $(filter ir2-branch,$*),tests/sbcl-unit/ir2-branch-helpers.txt tests/sbcl-unit/macro-helpers.txt compiler/sbcl/arm64-full-call.lisp compiler/sbcl/static-syms.lisp compiler/sbcl/arg-location.lisp compiler/sbcl/arm64-branch.lisp compiler/sbcl/arm64-immediate.lisp compiler/sbcl/block-walk.lisp) \
	  $(if $(filter ir2-flow block-walk,$*),tests/sbcl-unit/control-helpers.txt compiler/sbcl/ir1-functional.lisp) \
	  $(if $(filter return-info,$*),tests/sbcl-unit/return-info-helpers.txt compiler/sbcl/ltn.lisp compiler/sbcl/arg-location.lisp compiler/sbcl/dfo.lisp) \
	  $(if $(filter select-tagging,$*),tests/sbcl-unit/select-tagging-helpers.txt compiler/sbcl/vop-operands.lisp) \
	  $(if $(filter ir2-call,$*),tests/sbcl-unit/ir2-call-helpers.txt compiler/sbcl/vm-allocation-api.lisp compiler/sbcl/vm-allocation.lisp compiler/sbcl/ir2-lexical.lisp compiler/sbcl/stack-api.lisp compiler/sbcl/ir2-branch-api.lisp compiler/sbcl/ir2-branch.lisp compiler/sbcl/select-tagging.lisp tests/sbcl-unit/ir1-helpers.txt tests/sbcl-unit/raw-helpers.txt compiler/sbcl/ir2tran-api.lisp compiler/sbcl/ir2-api.lisp compiler/sbcl/vop-operands.lisp compiler/sbcl/ir2-flow-api.lisp compiler/sbcl/bignum-api.lisp compiler/sbcl/ltn.lisp) \
	  $(if $(filter static-syms arg-location arm64-move arm64-values arm64-return char-vop code-fixups code-stack,$*),tests/sbcl-unit/macro-helpers.txt) $(if $(filter constant-tn,$*),tests/sbcl-unit/constant-tn-helpers.txt compiler/sbcl/host.lisp) \
	  $(if $(filter ir1-namespace,$*),tests/sbcl-unit/namespace-helpers.txt) \
	  $(if $(filter ir1-node ir2-flow ir1-namespace ltn-select ir1-functional select-tagging gtn return-info block-walk ir2-branch entry represent life pack pack-vop copyprop ir2-opt ir1-lambda ir1-convert global-var stack coerce-operands,$*),tests/sbcl-unit/ir1-helpers.txt) $(if $(filter cross-misc cold-init globaldb info-store vop-existsp ref-ordering assem arm64-format fun-info assembly-trailer ir1-flow ir1-node ir2-flow ir1-namespace constant-tn arg-location arm64-move dfo tag-net select-tagging gtn return-info block-walk ir2-branch entry global-var arm64-values arm64-return char-vop code-fop,$*),tests/sbcl-unit/misc-helpers.txt) $(if $(filter defbangtype vop-operands tn ir2-block operand-parse meta-vmdef load-costs vop-records arm64-vop segment section label-branch codegen ir2tran ir2-template ltn-select ir1-functional arm64-entry represent life pack pack-vop copyprop ir2-opt ir1-lambda ir1-convert stack arm64-constant coerce-operands code-fixups code-stack,$*),tests/sbcl-unit/raw-helpers.txt) \
	  $(if $(filter layout-ids,$*),tests/sbcl-unit/macro-helpers.txt) $(if $(filter arm64-errors,$*),tests/sbcl-unit/arm64-errors-helpers.txt tests/sbcl-unit/macro-helpers.txt compiler/sbcl/arm64-tls.lisp compiler/sbcl/numeric-fop.lisp compiler/sbcl/sc-offset.lisp) \
	  $(if $(filter numeric-type,$*),tests/sbcl-unit/numeric-model-helpers.txt compiler/sbcl/primitive-type.lisp compiler/sbcl/arm64-immediate.lisp) \
	  $(if $(filter pin-transport,$*),tests/sbcl-unit/pin-transport-helpers.txt tests/sbcl-unit/macro-helpers.txt) \
	  $(if $(filter gc-tables,$*),tests/sbcl-unit/gc-tables-helpers.txt tests/sbcl-unit/macro-helpers.txt) \
	  $(if $(filter target-insts,$*),tests/sbcl-unit/target-insts-helpers.txt tests/sbcl-unit/macro-helpers.txt compiler/sbcl/arm64-target-api.lisp compiler/sbcl/bignum-api.lisp compiler/sbcl/arm64-vm.lisp compiler/sbcl/arm64-branch.lisp) \
	  $(if $(filter arm64-vector type-predicates,$*),tests/sbcl-unit/type-predicates-helpers.txt tests/sbcl-unit/macro-helpers.txt compiler/sbcl/arm64-coerce.lisp compiler/sbcl/arm64-move.lisp compiler/sbcl/arm64-values.lisp compiler/sbcl/arm64-system.lisp compiler/sbcl/arm64-assem-rtns.lisp compiler/sbcl/ir2-branch.lisp) \
	  $(if $(filter neon,$*),tests/sbcl-unit/neon-helpers.txt tests/sbcl-unit/macro-helpers.txt compiler/sbcl/bignum-api.lisp compiler/sbcl/arm64-values.lisp compiler/sbcl/arm64-move.lisp) \
	  $(if $(filter primitive-type,$*),tests/sbcl-unit/neon-type-helpers.txt compiler/sbcl/simd-pack.lisp) \
	  $(if $(filter backend,$*),tests/sbcl-unit/backend-helpers.txt compiler/sbcl/vm-vector.lisp compiler/sbcl/bignum-api.lisp compiler/sbcl/layout-id-api.lisp tests/sbcl-unit/neon-type-helpers.txt compiler/sbcl/simd-pack.lisp compiler/sbcl/arm64-neon-api.lisp compiler/sbcl/arm64-system-api.lisp compiler/sbcl/arm64-move.lisp compiler/sbcl/operand-parse.lisp compiler/sbcl/vop-api.lisp compiler/sbcl/primitive-api.lisp compiler/sbcl/cl-specials.lisp compiler/sbcl/modular-api.lisp compiler/sbcl/arm64-character-api.lisp compiler/sbcl/tn.lisp compiler/sbcl/emit-vop.lisp compiler/sbcl/load-costs.lisp compiler/sbcl/arm64-binop-api.lisp compiler/sbcl/arm64-sap-api.lisp compiler/sbcl/arm64-list-api.lisp compiler/sbcl/arm64-alloc-api.lisp compiler/sbcl/arm64-nlx-api.lisp compiler/sbcl/vop-operands.lisp compiler/sbcl/generator-api.lisp compiler/sbcl/select-tagging.lisp) \
	  $(if $(filter arm64-register arm64-format,$*),tests/sbcl-unit/register-helpers.txt) \
	  $(if $(filter section label-branch,$*),tests/sbcl-unit/section-helpers.txt compiler/sbcl/lists.lisp) \
	  $(if $(filter info-store,$*),tests/sbcl-unit/info-helpers.txt) \
	  $(if $(filter show,$*),tests/sbcl-unit/show-helpers.txt compiler/cl-symbols.lisp compiler/sbcl/show-api.lisp) \
	  $(if $(filter macroexpand,$*),tests/sbcl-unit/macro-helpers.txt compiler/sbcl/macroexpand.lisp compiler/sbcl/cl-specials.lisp) \
	  $(if $(filter constantp,$*),tests/sbcl-unit/constant-helpers.txt compiler/sbcl/constantp-api.lisp) \
	  $(if $(filter cross-byte,$*),tests/sbcl-unit/byte-helpers.txt compiler/cl-control.lisp) \
	  $(SOURCE) compiler/cl-state.lisp compiler/sbcl/generated.lisp \
	  compiler/sbcl/compiler.lisp compiler/sbcl/runtime.lisp compiler/sbcl/characters.lisp \
	  compiler/cl-reader.lisp compiler/cl-math.lisp compiler/cl-functions.lisp compiler/cl-data.lisp compiler/cl-generic.lisp compiler/cl-sequences.lisp \
	  compiler/sbcl/float-api.lisp compiler/sbcl/cross-api.lisp compiler/sbcl/fasl.lisp compiler/sbcl/fasl-objects.lisp > "$$probe"; \
	cat $(DIALECT_RUNTIME) runtime/sbcl/lanes.lisp $(if $(filter allocation-region,$*),runtime/sbcl/regions.lisp) compiler/sbcl/float.lisp compiler/sbcl/float-trap.lisp \
	  compiler/sbcl/bignum-float.lisp compiler/sbcl/cross-float-reader.lisp compiler/sbcl/cross-float.lisp \
	  compiler/sbcl/sxhash.lisp compiler/sbcl/irrat.lisp compiler/sbcl/complex.lisp \
	  compiler/sbcl/array.lisp compiler/sbcl/specializable-array.lisp compiler/sbcl/structure-ctor.lisp \
	  compiler/sbcl/bignum-bits.lisp $(if $(filter bit-bash,$*),compiler/sbcl/bit-bash.lisp) \
	  $(if $(filter random-state random-layout random-integer random-float string-hash,$*),tests/sbcl-unit/random-words.lisp compiler/sbcl/random-state.lisp compiler/sbcl/bignum-random.lisp compiler/sbcl/target-random.lisp) \
	  $(if $(filter numeric-type,$*),compiler/sbcl/type-class.lisp compiler/sbcl/vm-type.lisp) $(if $(filter raw-layout raw-slots random-layout numeric-type,$*),compiler/sbcl/numeric-type.lisp compiler/sbcl/raw-slots.lisp) \
	  compiler/sbcl/function-names.lisp compiler/sbcl/early-extensions.lisp compiler/sbcl/numeric-fop.lisp compiler/sbcl/exact-fop.lisp compiler/sbcl/text-fop.lisp compiler/sbcl/debug-var-io.lisp compiler/sbcl/arm64-fixup.lisp tests/sbcl-unit/state.lisp \
	  $(if $(filter primordial uncross,$*),compiler/sbcl/primordial.lisp compiler/sbcl/uncross.lisp) \
	  $(if $(filter backq constantp,$*),compiler/sbcl/backq.lisp) $(if $(filter constantp,$*),compiler/sbcl/constantp.lisp) \
	  $(if $(filter vop-records,$*),compiler/sbcl/tn.lisp compiler/sbcl/vop-records.lisp) \
	  $(if $(filter load-costs,$*),compiler/sbcl/load-costs.lisp) $(if $(filter sset,$*),compiler/sbcl/sset.lisp) \
	  $(if $(filter ref-ordering operand-parse meta-vmdef,$*),compiler/sbcl/tn.lisp compiler/sbcl/ref-ordering.lisp) \
	  $(if $(filter operand-parse meta-vmdef,$*),compiler/sbcl/operand-parse.lisp) $(if $(filter meta-vmdef,$*),compiler/sbcl/meta-vmdef.lisp) \
	  $(if $(filter policy,$*),compiler/sbcl/policy.lisp) $(if $(filter tn ir2-block,$*),compiler/sbcl/tn.lisp compiler/sbcl/emit-vop.lisp) \
	  $(if $(filter static-syms arg-location arm64-move arm64-values arm64-return char-vop,$*),compiler/sbcl/static-syms.lisp) $(if $(filter constant-tn,$*),compiler/sbcl/tn.lisp compiler/sbcl/constant-tn.lisp compiler/sbcl/boxed-constants.lisp) \
	  $(if $(filter arm64-move arm64-values arm64-return char-vop,$*),compiler/sbcl/arm64-register.lisp compiler/sbcl/arm64-move.lisp compiler/sbcl/arm64-foreign-move.lisp compiler/sbcl/arm64-coerce.lisp) \
	  $(if $(filter ltn-select,$*),compiler/sbcl/ir1-node.lisp compiler/sbcl/ir1-opt.lisp compiler/sbcl/ltn-select.lisp) \
	  $(if $(filter ir2-call,$*),compiler/sbcl/vm-ir2tran.lisp compiler/sbcl/ir1-node.lisp compiler/sbcl/ir1-opt.lisp compiler/sbcl/ir2-template-api.lisp compiler/sbcl/arm64-vop.lisp compiler/sbcl/codegen.lisp) \
	  $(if $(filter ir2-template ir2-call ltn-select,$*),compiler/sbcl/ir1-flow.lisp compiler/sbcl/ir2-template.lisp) \
	  $(if $(filter ir2tran ir2-template ltn-select,$*),compiler/sbcl/tn.lisp) $(if $(filter ir2tran ir2-template ir2-call ltn-select,$*),compiler/sbcl/vop-existsp.lisp compiler/sbcl/emit-vop.lisp compiler/sbcl/ir2tran.lisp) \
	  $(if $(filter arg-location arm64-move arm64-values arm64-return char-vop,$*),compiler/sbcl/tn.lisp compiler/sbcl/sc-offset.lisp compiler/sbcl/arg-location.lisp) \
	  $(if $(filter ir1-namespace,$*),compiler/sbcl/ir1-namespace.lisp) \
	  $(if $(filter ir2-flow,$*),compiler/sbcl/ltn.lisp compiler/sbcl/control.lisp compiler/sbcl/ir2-flow.lisp) \
	  $(if $(filter entry-segment,$*),compiler/sbcl/arm64-system.lisp compiler/sbcl/arm64-binop-constant.lisp compiler/sbcl/arm64-memory.lisp compiler/sbcl/arm64-nlx.lisp compiler/sbcl/arm64-tls.lisp compiler/sbcl/arm64-tramps.lisp compiler/sbcl/arm64-array-routines.lisp compiler/sbcl/arm64-assem-rtns.lisp compiler/sbcl/arm64-unwind.lisp compiler/sbcl/arm64-assem-file.lisp runtime/sbcl/regions.lisp compiler/sbcl/arm64-alloc.lisp compiler/sbcl/arm64-alloc-emit.lisp compiler/sbcl/arm64-foreign-move.lisp compiler/sbcl/arm64-show.lisp compiler/sbcl/arm64-call-out.lisp compiler/sbcl/arm64-support.lisp compiler/sbcl/arm64-inline.lisp compiler/sbcl/assembly-trailer.lisp compiler/sbcl/section.lisp compiler/sbcl/arm64-branch.lisp compiler/sbcl/emit-vop.lisp compiler/sbcl/arm64-vop.lisp) \
	  $(if $(filter debug-dump,$*),compiler/sbcl/tn.lisp compiler/sbcl/vop-existsp.lisp compiler/sbcl/ir1-flow.lisp compiler/sbcl/ir1-node.lisp compiler/sbcl/ir1-opt.lisp compiler/sbcl/sc-offset.lisp compiler/sbcl/debug-dump.lisp) \
	  $(if $(filter dump-code,$*),compiler/sbcl/tn.lisp compiler/sbcl/sset.lisp compiler/sbcl/arm64-register.lisp compiler/sbcl/assem.lisp tests/sbcl-unit/segment-words.lisp compiler/sbcl/segment.lisp compiler/sbcl/codegen.lisp compiler/sbcl/code-fop.lisp compiler/sbcl/fasl-header.lisp compiler/sbcl/dump-literal.lisp compiler/sbcl/dump-code.lisp compiler/sbcl/arm64-entry.lisp compiler/sbcl/arm64-move.lisp compiler/sbcl/arm64-coerce.lisp compiler/sbcl/static-syms.lisp compiler/sbcl/sc-offset.lisp compiler/sbcl/arg-location.lisp tests/sbcl-unit/eq-table.lisp) \
	  $(if $(filter fasl-header fop-stack literal-group,$*),compiler/sbcl/fasl-header.lisp) $(if $(filter fop-stack literal-group,$*),compiler/sbcl/fop-stack.lisp) \
	  $(if $(filter literal-group,$*),compiler/sbcl/fop-symbols.lisp compiler/sbcl/dump-literal.lisp tests/sbcl-unit/eq-table.lisp) \
	  $(if $(filter code-fop code-stack,$*),compiler/sbcl/tn.lisp compiler/sbcl/codegen.lisp compiler/sbcl/code-fop.lisp compiler/sbcl/genesis-code.lisp compiler/sbcl/core-code.lisp) \
	  $(if $(filter code-stack,$*),compiler/sbcl/sset.lisp compiler/sbcl/assem.lisp compiler/sbcl/segment.lisp compiler/sbcl/code-stack.lisp tests/sbcl-unit/segment-words.lisp) \
	  $(if $(filter entry-segment code-fixups code-stack,$*),compiler/sbcl/code-fixups.lisp) \
	  $(if $(filter entry,$*),compiler/sbcl/entry.lisp) $(if $(filter arm64-entry entry-segment,$*),compiler/sbcl/arm64-entry.lisp) $(if $(filter entry-segment arm64-constant,$*),compiler/sbcl/arm64-constant.lisp) \
	  $(if $(filter ir2-branch,$*),compiler/sbcl/arm64-conditional-move.lisp compiler/sbcl/arm64-register.lisp compiler/sbcl/ir2-branch.lisp) \
	  $(if $(filter block-walk,$*),compiler/sbcl/ltn.lisp compiler/sbcl/control.lisp compiler/sbcl/block-walk.lisp) \
	  $(if $(filter ir2-flow ir2-opt select-tagging tag-net,$*),tests/sbcl-unit/eq-table.lisp) \
	  $(if $(filter coerce-operands,$*),compiler/sbcl/coerce-operands.lisp) $(if $(filter copyprop ir2-opt coerce-operands,$*),compiler/sbcl/emit-vop.lisp compiler/sbcl/ir2tran.lisp) \
	  $(if $(filter copyprop,$*),compiler/sbcl/sset.lisp compiler/sbcl/copyprop.lisp) $(if $(filter ir2-opt,$*),compiler/sbcl/ir2-flow.lisp compiler/sbcl/ir2-opt.lisp) \
	  $(if $(filter pack-vop,$*),compiler/sbcl/sset.lisp compiler/sbcl/assem.lisp compiler/sbcl/arm64-register.lisp compiler/sbcl/arm64-vop.lisp compiler/sbcl/emit-vop.lisp compiler/sbcl/codegen.lisp compiler/sbcl/tn-prune.lisp compiler/sbcl/represent.lisp tests/sbcl-unit/segment-words.lisp) \
	  $(if $(filter pack,$*),compiler/sbcl/emit-vop.lisp) $(if $(filter pack pack-vop,$*),tests/sbcl-unit/pack-move.lisp compiler/sbcl/pack.lisp compiler/sbcl/pack-saves.lisp compiler/sbcl/pack-greedy.lisp) \
	  $(if $(filter ir1-lambda ir1-convert,$*),compiler/sbcl/sset.lisp compiler/sbcl/ir1-functional.lisp compiler/sbcl/ir1-lambda.lisp) \
	  $(if $(filter ir1-convert,$*),compiler/sbcl/parse-body.lisp compiler/sbcl/ir1-required.lisp compiler/sbcl/ir1-set.lisp compiler/sbcl/ir1-convert.lisp compiler/sbcl/ir1-namespace.lisp compiler/sbcl/dfo.lisp compiler/sbcl/dominators.lisp compiler/sbcl/loop.lisp tests/sbcl-unit/eq-table.lisp) \
	  $(if $(filter component,$*),$(SBCL_COMPONENT_UNITS) tests/sbcl-unit/segment-words.lisp tests/sbcl-unit/eq-table.lisp) \
	  $(if $(filter life pack pack-vop,$*),compiler/sbcl/life.lisp compiler/sbcl/life-flow.lisp compiler/sbcl/life-save.lisp compiler/sbcl/life-post.lisp compiler/sbcl/life-alias.lisp) \
	  $(if $(filter represent,$*),compiler/sbcl/emit-vop.lisp compiler/sbcl/ir2tran.lisp compiler/sbcl/represent.lisp compiler/sbcl/tn-prune.lisp) \
	  $(if $(filter return-info,$*),compiler/sbcl/return-info.lisp) \
	  $(if $(filter char-vop,$*),compiler/sbcl/arm64-character.lisp compiler/sbcl/arm64-immediate.lisp) \
	  $(if $(filter arm64-return,$*),compiler/sbcl/arm64-return.lisp compiler/sbcl/arm64-full-call.lisp) $(if $(filter arm64-return entry-segment,$*),compiler/sbcl/arm64-frame.lisp) \
	  $(if $(filter stack,$*),compiler/sbcl/stack.lisp compiler/sbcl/stack-stage.lisp compiler/sbcl/dynamic-extent.lisp) $(if $(filter arm64-values arm64-return,$*),compiler/sbcl/arm64-values.lisp) \
	  $(if $(filter global-var ir1-convert component,$*),compiler/sbcl/global-var.lisp) $(if $(filter ir1-convert component,$*),compiler/sbcl/ir1-primitive.lisp compiler/sbcl/integer-interval.lisp compiler/sbcl/bitops-derive-type.lisp) \
	  $(if $(filter gtn,$*),compiler/sbcl/gtn.lisp) \
	  $(if $(filter tag-net,$*),compiler/sbcl/tn.lisp) $(if $(filter tag-net select-tagging,$*),compiler/sbcl/tag-net.lisp) $(if $(filter select-tagging,$*),compiler/sbcl/select-tagging.lisp) \
	  $(if $(filter dfo,$*),compiler/sbcl/dfo.lisp compiler/sbcl/dominators.lisp compiler/sbcl/loop.lisp) \
	  $(if $(filter ir1-functional,$*),compiler/sbcl/sset.lisp compiler/sbcl/ir1-functional.lisp) \
	  $(if $(filter ir1-flow ir1-node ir2-flow ir1-namespace dfo ir1-functional select-tagging gtn return-info block-walk ir2-branch entry represent life pack pack-vop copyprop ir2-opt ir1-lambda ir1-convert global-var stack coerce-operands,$*),compiler/sbcl/tn.lisp compiler/sbcl/vop-existsp.lisp compiler/sbcl/ir1-flow.lisp) $(if $(filter ir1-node ir2-flow ir1-namespace ir1-functional select-tagging gtn return-info block-walk ir2-branch entry represent life pack pack-vop copyprop ir2-opt ir1-lambda ir1-convert global-var stack coerce-operands,$*),compiler/sbcl/ir1-node.lisp compiler/sbcl/ir1-opt.lisp) \
	  $(if $(filter arm64-c-call,$*),compiler/sbcl/alien-unparse.lisp compiler/sbcl/alien-parse.lisp compiler/sbcl/alien-type.lisp compiler/sbcl/alien-record.lisp compiler/sbcl/alien-args.lisp compiler/sbcl/arm64-c-call.lisp compiler/sbcl/arm64-foreign-move.lisp compiler/sbcl/arm64-c-call-api.lisp) $(if $(filter arm64-vm backend,$*),compiler/sbcl/arm64-vm.lisp) $(if $(filter primitive-type backend,$*),compiler/sbcl/primitive-type.lisp) \
	  $(if $(filter layout-ids,$*),compiler/sbcl/layout-id-defs.lisp compiler/sbcl/layout-ids.lisp) $(if $(filter arm64-errors,$*),compiler/sbcl/arm64-errors.lisp compiler/sbcl/arm64-error-defs.lisp) \
	  $(if $(filter arm64-vector,$*),compiler/sbcl/arm64-register.lisp compiler/sbcl/arm64-immediate.lisp compiler/sbcl/arm64-vector.lisp compiler/sbcl/arm64-vector-defs.lisp) \
	  $(if $(filter pinning,$*),compiler/sbcl/pinned-objects.lisp) \
	  $(if $(filter gc-tables,$*),compiler/sbcl/arm64-type-defs.lisp compiler/sbcl/gc-table-defs.lisp compiler/sbcl/gc-tables.lisp) \
	  $(if $(filter target-insts,$*),compiler/sbcl/arm64-target-insts.lisp) \
	  $(if $(filter type-predicates,$*),compiler/sbcl/arm64-register.lisp compiler/sbcl/arm64-immediate.lisp compiler/sbcl/arm64-types.lisp compiler/sbcl/arm64-integer-tests.lisp compiler/sbcl/arm64-layout.lisp compiler/sbcl/generic-vops.lisp compiler/sbcl/arm64-raw-slot.lisp) $(if $(filter type-predicates backend,$*),compiler/sbcl/type-vop-macros.lisp compiler/sbcl/arm64-type-defs.lisp) \
	  $(if $(filter vop-existsp backend vop-operands load-costs,$*),compiler/sbcl/vop-existsp.lisp) $(if $(filter vop-operands,$*),compiler/sbcl/vop-operands.lisp) $(if $(filter backend neon,$*),compiler/sbcl/arm64-neon-defs.lisp) $(if $(filter neon,$*),compiler/sbcl/arm64-register.lisp compiler/sbcl/arm64-neon.lisp compiler/sbcl/simd-pack.lisp compiler/sbcl/arm64-immediate.lisp) $(if $(filter backend,$*),compiler/sbcl/arm64-vector-defs.lisp compiler/sbcl/vm-allocation.lisp compiler/sbcl/primitive-object-defs.lisp compiler/sbcl/primitive-objects.lisp compiler/sbcl/layout-ids.lisp compiler/sbcl/layout-id-defs.lisp compiler/sbcl/arm64-error-defs.lisp compiler/sbcl/vm-array.lisp compiler/sbcl/arm64-type-templates.lisp compiler/sbcl/arm64-system-defs.lisp compiler/sbcl/arm64-intrinsics.lisp compiler/sbcl/arm64-memory-defs.lisp compiler/sbcl/arm64-intrinsic-api.lisp compiler/sbcl/assembly-vop.lisp compiler/sbcl/arm64-routines.lisp compiler/sbcl/assembly-registers.lisp compiler/sbcl/ref-ordering.lisp compiler/sbcl/vmdef.lisp compiler/sbcl/move-costs.lisp compiler/sbcl/arm64-register.lisp compiler/sbcl/arm64-binops.lisp compiler/sbcl/arm64-binop-constant.lisp compiler/sbcl/saptran.lisp compiler/sbcl/arm64-sap-defs.lisp compiler/sbcl/arm64-sap.lisp compiler/sbcl/template-tagging.lisp) \
	  $(if $(filter packed-info globaldb info-store,$*),compiler/sbcl/packed-info.lisp) $(if $(filter globaldb info-store,$*),compiler/sbcl/early-globaldb.lisp) \
	  $(if $(filter info-store,$*),compiler/sbcl/globaldb.lisp) $(if $(filter globaldb-forms,$*),compiler/sbcl/globaldb-forms.lisp) \
	  $(if $(filter parse-body,$*),compiler/sbcl/parse-body.lisp) $(if $(filter defbangtype,$*),compiler/sbcl/defbangtype.lisp) \
	  $(if $(filter cold-init,$*),compiler/sbcl/cold-init.lisp) $(if $(filter load-form,$*),compiler/sbcl/load-form.lisp) \
	  $(if $(filter cross-misc,$*),compiler/sbcl/cross-misc.lisp) \
	  $(if $(filter show,$*),compiler/sbcl/show.lisp) $(if $(filter cross-condition,$*),compiler/sbcl/cross-condition.lisp) \
	  $(if $(filter arm64-register assem arm64-format arm64-vop segment label-branch codegen assembly-trailer ir2-call arm64-entry entry-segment arm64-constant code-fixups,$*),compiler/sbcl/arm64-register.lisp) \
	  $(if $(filter assem arm64-format arm64-vop segment label-branch codegen assembly-trailer ir2-call arm64-entry entry-segment arm64-constant code-fixups,$*),compiler/sbcl/tn.lisp compiler/sbcl/sset.lisp compiler/sbcl/assem.lisp tests/sbcl-unit/segment-words.lisp) \
	  $(if $(filter segment label-branch arm64-entry entry-segment arm64-constant code-fixups,$*),compiler/sbcl/segment.lisp) \
	  $(if $(filter section,$*),compiler/sbcl/tn.lisp) $(if $(filter section label-branch,$*),compiler/sbcl/section.lisp) \
	  $(if $(filter label-branch,$*),compiler/sbcl/arm64-branch.lisp compiler/sbcl/arm64-test-branch.lisp compiler/sbcl/arm64-immediate.lisp) \
	  $(if $(filter assembly-trailer,$*),compiler/sbcl/assembly-trailer.lisp) \
	  $(if $(filter arm64-vop codegen,$*),compiler/sbcl/emit-vop.lisp compiler/sbcl/arm64-vop.lisp) $(if $(filter codegen,$*),compiler/sbcl/codegen.lisp) \
	  $(if $(filter fun-info,$*),compiler/sbcl/tn.lisp compiler/sbcl/fun-info.lisp) \
	  $(if $(filter arm64-format,$*),compiler/sbcl/arm64-emitters.lisp compiler/sbcl/arm64-format.lisp) \
	  $(if $(filter early-vm,$*),compiler/sbcl/early-vm.lisp) $(if $(filter arm64-immediate backend entry-segment,$*),compiler/sbcl/arm64-immediate.lisp) \
	  $(if $(filter cross-io,$*),compiler/sbcl/cross-io.lisp) \
	  $(if $(filter cross-modular,$*),compiler/sbcl/modarith.lisp compiler/sbcl/cross-modular.lisp) \
	  $(if $(filter cross-byte,$*),compiler/sbcl/cross-byte.lisp) \
	  $(if $(filter sharp-reader,$*),compiler/sbcl/sharpm.lisp compiler/sbcl/character-names.lisp) \
	  $(if $(filter raw-slots,$*),compiler/sbcl/structure-fields.lisp compiler/sbcl/structure-io.lisp compiler/sbcl/structure-storage.lisp compiler/sbcl/instance.lisp) \
	  >> "$$probe"; \
	if test -n "$(filter arm64-entry policy,$*)"; then \
	  awk 'NR==FNR {for(i=1;i<=NF;i++) want[$$i]=1; next} /^\(defun / {keep=($$2 in want || $$2 ~ /^(ae-|sg-|po-)/)} keep' \
	    tests/sbcl-unit/$*-helpers.txt "$$probe" > "$$probe.selected"; \
	  mv "$$probe.selected" "$$probe"; \
	fi; \
	cat $(if $(filter finite,$*),tests/sbcl-float.lisp,tests/sbcl-unit/$*.lisp) >> "$$probe"; \
	if test -n "$(filter arm64-entry policy fop-class fop-roundtrip synonym-stream restart-owners,$*)"; then \
	  trap 'rm -f "$$probe" "$$probe.driver"' EXIT; \
	  "$(ARM_OUT)/lispect" run compiler/sbcl/driver.lisp --unit-driver > "$$probe.driver"; \
	  "$(ARM_OUT)/lispect" run "$$probe.driver" run "$$probe"; \
	elif test "$*" = pin-transport; then \
	  trap 'rm -f "$$probe" "$$probe.memory"' EXIT; \
	  "$(ARM_OUT)/lispect" run "$$probe" > "$$probe.memory"; \
	  cat tests/sbcl-unit/pin-memory.txt >> "$$probe.memory"; \
	  "$(ARM_OUT)/lispect" run "$$probe.memory"; \
	elif test "$*" = component; then \
	  value=$$("$(ARM_OUT)/lispect" run "$$probe" native); \
	  test "$$value" = "$$(printf '731\n42')" || { echo "expected 731 and 42, got $$value" >&2; exit 1; }; \
	else "$(ARM_OUT)/lispect" run "$$probe"; fi
.PHONY: test-sbcl-cross-char test-sbcl-char-order
test-sbcl-cross-char test-sbcl-char-order: test-sbcl-%:
	@set -eu; test -x "$(ARM_OUT)/lispect"; \
	probe=$$(mktemp "$(ARM_OUT)/character.XXXXXXXX"); \
	trap 'rm -f "$$probe"' EXIT; \
	awk '/^\(defun / {keep=($$2 ~ /^(iv-num|one|two|add|get|pos|ci-type-error|ci-ok|ci-exit|ci-nil|ci-error|dt-max|dt-min|missing|found|lookup|lookup-before|ci-get|ci-put|ci-find|ci-table|ci-bucket|sp-hmix|sp-code-case|sp-equal-char-code|sp-two-char-equal|sp-char-range|sp-range|sp-field-at|sp-relation|sp-compare-codes|ci-null)$$/)} keep' \
	  $(SOURCE) compiler/cl-state.lisp compiler/sbcl/generated.lisp compiler/sbcl/characters.lisp > "$$probe"; \
	cat $(DIALECT_RUNTIME) compiler/sbcl/cross-char.lisp tests/sbcl-$*.lisp >> "$$probe"; \
	"$(ARM_OUT)/lispect" run "$$probe"
test-sbcl-early test-sbcl-host test-sbcl-views: cl-image
	@set -eu; name="$(@:test-sbcl-%=%)"; input="tests/cl-image/$$name.cl"; \
	mkdir -p "$(SBCL_WORK)"; \
	sbcl --noinform --no-sysinit --no-userinit --non-interactive --eval '(setq *print-pretty* nil)' --load "$$input" > "$(SBCL_WORK)/$$name.ref"; \
	$(ARM_OUT)/lispect-cl --require-true "$$input" > "$(SBCL_WORK)/$$name.actual"; \
	cmp "$(SBCL_WORK)/$$name.ref" "$(SBCL_WORK)/$$name.actual"; \
	if test "$$name" = early; then \
	  version=$$($(ARM_OUT)/lispect-cl --require-true tests/cl-image/identity.cl); \
	  test "lispect $$version" = "$$($(ARM_OUT)/lispect --version)"; \
	elif test "$$name" = host; then \
	  answer=$$(printf '%s\n' '(defun inc (x) (1+ x))' '(princ (inc 41))' | $(ARM_OUT)/lispect-cl --require-true --stdin); \
	  test "$$answer" = 42; \
	  if printf '%s\n' '(error "host abort")' | $(ARM_OUT)/lispect-cl --stdin 2>"$(SBCL_WORK)/abort.log"; then exit 1; fi; \
	  grep -q 'host abort' "$(SBCL_WORK)/abort.log"; \
	fi
# Upstream make-config.sh runs clean.sh. Keep each attempt in an isolated
# clone, including its executable, log and configuration for diagnosis.
bootstrap-sbcl: cl-image
	@set -eu; test "$$(git -C "$(SBCL_SOURCE)" rev-parse HEAD)" = "$(SBCL_REV)"; \
	mkdir -p "$(SBCL_WORK)"; run=$$(mktemp -d "$(abspath $(SBCL_WORK))/host.XXXXXXXX"); \
	echo "Build log $$run/build.log"; \
	git -c advice.detachedHead=false clone -q --no-local "$(abspath $(SBCL_SOURCE))" "$$run/src"; \
	test "$$(git -C "$$run/src" rev-parse HEAD)" = "$(SBCL_REV)"; \
	cp "$(ARM_OUT)/lispect-cl" "$$run/lispect-cl"; \
	"$(ARM_OUT)/lispect" run compiler/sbcl/ucd-port.lisp "$$run/src/tools-for-build/ucd.lisp" > "$$run/ucd.lisp"; \
	"$(ARM_OUT)/lispect" run compiler/sbcl/cold-reader-port.lisp "$$run/src/src/cold/shebang.lisp" > "$$run/shebang.lisp"; \
	mv "$$run/ucd.lisp" "$$run/src/tools-for-build/ucd.lisp"; \
	mv "$$run/shebang.lisp" "$$run/src/src/cold/shebang.lisp"; \
	if test "$(SBCL_ARM64_SOURCE_HOST)" = 1; then sh tools/sbcl-xc-setup.sh "$$run/src"; fi; \
	cd "$$run/src"; \
	sh make.sh --prefix="$$run/prefix" --xc-host="$$run/lispect-cl $(if $(filter 1,$(SBCL_ARM64_SOURCE_HOST)),--sbcl-source-host )--stdin --trace --build-root=$$run/src --step-limit=$(SBCL_HOST_STEP_LIMIT)" >"$$run/build.log" 2>&1 || \
	  { rc=$$?; tail -n 12 "$$run/build.log"; exit "$$rc"; }; \
	test -s output/sbcl.core && test -x src/runtime/sbcl

.PHONY: test-sbcl-ucd
test-sbcl-ucd: $(SBCL_TOOL) cl-image
	@set -eu; mkdir -p "$(SBCL_WORK)"; \
	probe="$(SBCL_WORK)/ucd-probe.lisp"; \
	$(SBCL_TOOL) --defuns "$(SBCL_SOURCE)/tools-for-build/ucd.lisp" \
	  split-string parse-codepoints parse-codepoint-range ordered-ranges-member unallocated-bidi-class hash-misc > "$$probe"; \
	cat tests/cl-image/ucd.cl >> "$$probe"; \
	sbcl --noinform --no-sysinit --no-userinit --non-interactive --eval '(setq *print-pretty* nil)' --load "$$probe" > "$$probe.ref"; \
	$(ARM_OUT)/lispect-cl --require-true "$$probe" > "$$probe.actual"; \
	cmp "$$probe.ref" "$$probe.actual"

.PHONY: test-sbcl-exports
test-sbcl-exports: cl-image
	@set -eu; mkdir -p "$(SBCL_WORK)"; \
	form='(do-external-symbols (s :cl) (write-line (symbol-name s)))'; \
	sbcl --noinform --no-userinit --no-sysinit --non-interactive --eval "$$form" > "$(SBCL_WORK)/exports.sbcl"; \
	printf '%s\n' "$$form" | $(ARM_OUT)/lispect-cl --stdin > "$(SBCL_WORK)/exports.lp"; \
	LC_ALL=C sort "$(SBCL_WORK)/exports.sbcl" > "$(SBCL_WORK)/exports.ref"; \
	LC_ALL=C sort "$(SBCL_WORK)/exports.lp" > "$(SBCL_WORK)/exports.actual"; \
	test "$$(wc -l < "$(SBCL_WORK)/exports.actual")" -eq 978; \
	cmp "$(SBCL_WORK)/exports.ref" "$(SBCL_WORK)/exports.actual"

.PHONY: test-sbcl-hash
test-sbcl-hash: $(SBCL_TOOL) cl-image
	@set -eu; mkdir -p "$(SBCL_WORK)"; \
	probe="$(SBCL_WORK)/hash-probe.lisp"; \
	$(SBCL_TOOL) --defuns "$(SBCL_SOURCE)/tools-for-build/ucd.lisp" hash-misc > "$$probe"; \
	cat tests/cl-image/hash-misc.cl >> "$$probe"; \
	sbcl --noinform --no-sysinit --no-userinit --non-interactive --load "$$probe" > "$$probe.ref"; \
	$(ARM_OUT)/lispect-cl --step-limit=30000 --require-true "$$probe" > "$$probe.actual"; \
	cmp "$$probe.ref" "$$probe.actual"

.PHONY: test-sbcl-decomposition
test-sbcl-decomposition: $(SBCL_TOOL) cl-image
	@set -eu; mkdir -p "$(SBCL_WORK)"; \
	probe="$(SBCL_WORK)/decomposition-probe.lisp"; \
	cat tests/cl-image/decomposition.cl > "$$probe"; \
	$(SBCL_TOOL) --defuns "$(SBCL_SOURCE)/tools-for-build/ucd.lisp" \
	  hash-misc expand-decomposition fixup-decompositions >> "$$probe"; \
	cat tests/cl-image/decomposition-check.cl >> "$$probe"; \
	sbcl --noinform --no-sysinit --no-userinit --non-interactive --load "$$probe" > "$$probe.ref"; \
	LISPECT_CL_SMALL_HEAP=1 $(ARM_OUT)/lispect-cl --step-limit=10000 --require-true "$$probe" > "$$probe.actual"; \
	cmp "$$probe.ref" "$$probe.actual"
