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

$(ARM_OUT)/lispect: $(NATIVE_INPUTS) Makefile
	$(MAKE) bootstrap-arm64

bootstrap-arm64: check-kernel
	mkdir -p $(ARM_OUT)
	@set -eu; dir=$$(mktemp -d "$(abspath $(ARM_OUT))/bootstrap.XXXXXXXX"); \
	trap 'rm -rf "$$dir"' EXIT; \
	host="$(BOOT_HOST)"; \
	if test -z "$$host"; then \
	  shasum -a 256 -c bootstrap/lispect-arm64.sha256; \
	  gzip -dc bootstrap/lispect-arm64.gz > "$$dir/seed"; \
	  chmod 700 "$$dir/seed"; codesign --verify --strict "$$dir/seed"; host="$$dir/seed"; \
	fi; \
	"$$host" run --arm64 bootstrap/build.lisp "$$host" "$$dir"; \
	$(MAKE) selfhost-arm64 ARM_HOST="$$dir/b/first"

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

test-arm64: arm64 check-kernel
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
$(ARM_OUT)/lispect-emacs: $(ARM_OUT)/lispect compiler/emacs-module.lisp compiler/emacs-native.lisp $(SOURCE)
	mkdir -p $(ARM_OUT)
	sed '$$d' $(SOURCE) > $(ARM_OUT)/emacs-module.lisp
	cat compiler/emacs-native.lisp compiler/emacs-module.lisp >> $(ARM_OUT)/emacs-module.lisp
	$(ARM_OUT)/lispect build --arm64 $(ARM_OUT)/emacs-module.lisp -o $@

EMACS_INCLUDE ?= $(HOME)/Applications/Emacs.app/Contents/Resources/include
EMACS_OUT ?= target/emacs/tree
EMACS_JOBS ?= 6
EMACS_FORMAT ?= module
.PHONY: emacs-tree
# Build every textual input, including test resources. Never load the tree.
emacs-tree: emacs-module
	@test -n "$(EMACS_SOURCE)" && test -d "$(EMACS_SOURCE)/lisp"
	@test "$(EMACS_FORMAT)" = eln || { test "$(EMACS_FORMAT)" = module && test -f "$(EMACS_INCLUDE)/emacs-module.h"; }
	@mkdir -p "$(EMACS_OUT)"
	@set -eu; export out="$(abspath $(EMACS_OUT))" tool="$(abspath $(ARM_OUT))/lispect-emacs" inc="$(EMACS_INCLUDE)" format="$(EMACS_FORMAT)"; \
	cd "$(EMACS_SOURCE)"; \
	find . -type f -name '*.el' -print0 | xargs -0 -P $(EMACS_JOBS) -n 8 sh -c '\
	  for file do \
	    dest="$$out/$${file%.el}"; mkdir -p "$${dest%/*}" || exit 1; \
	    if test "$$(head -c 4 "$$file")" = ";ELC"; then printf "BYTECODE\t%s\n" "$$file"; \
	    elif test "$$format" = eln; then "$$tool" eln "$$file" "$$dest.eln" -O0 "--deps=$${file%/*}" 2>"$$dest.eln.log" || printf "FAILED\t%s\n" "$$file"; \
	    elif ! "$$tool" mixed "$$file" "$$dest.dylib" "$$inc" -O0 2>"$$dest.dylib.log"; then printf "FAILED\t%s\n" "$$file"; fi; \
	  done' sh > "$$out/unsorted.tsv"; \
	LC_ALL=C sort "$$out/unsorted.tsv" > "$$out/manifest.tsv"; \
	awk -F '\t' '$$1=="FAILED"{bad++;next} $$1=="BYTECODE"{skip++;next} {ok++; defs+=$$3; candidates+=$$4} END{printf "%d modules, %d errors, %d binary files, %d/%d direct defun candidates\n",ok,bad,skip,candidates,defs; exit bad!=0}' "$$out/manifest.tsv"

.PHONY: test-emacs-module benchmark-emacs
test-emacs-module: emacs-module
	$(ARM_OUT)/lispect run tests/emacs-module.lisp $(ARM_OUT)/lispect-emacs $(ARM_OUT)/emacs-test.dylib "$(EMACS_INCLUDE)"

benchmark-emacs: emacs-module
	@test -n "$(EMACS_SOURCE)" && test -d "$(EMACS_SOURCE)/lisp"
	@mkdir -p target/emacs/timing
	$(ARM_OUT)/lispect run bench/emacs/compare.lisp "$(EMACS_SOURCE)" "$(CURDIR)/target/emacs/timing" "$(abspath $(ARM_OUT))/lispect-emacs" "$(EMACS_INCLUDE)" > target/emacs/results.tsv
	@cut -f1-3,5-6 target/emacs/results.tsv

.PHONY: test-emacs-native benchmark-emacs-native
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
emacs-editor: emacs-module
	@test -f "$(EMACS_SOURCE)/lisp/simple.el"
	mkdir -p target/emacs/editor
	sed '$$d' $(ARM_OUT)/emacs-module.lisp > target/emacs/editor/pick.lisp
	cat bench/emacs/editor.lisp >> target/emacs/editor/pick.lisp
	$(ARM_OUT)/lispect run target/emacs/editor/pick.lisp "$(EMACS_SOURCE)" > target/emacs/editor/commands.el
	$(ARM_OUT)/lispect-emacs eln-strict target/emacs/editor/commands.el target/emacs/editor/commands.eln

test-emacs-editor: emacs-editor
	emacs -Q --batch -l tests/emacs-editor.el
	emacs -Q --batch -l bench/emacs/editor-driver.el

.PHONY: emacs-core
emacs-core: $(ARM_OUT)/lispect-core
$(ARM_OUT)/lispect-core: $(ARM_OUT)/lispect compiler/emacs-core.lisp bootstrap/native.lisp $(SOURCE)
	sed '$$d' $(SOURCE) > $(ARM_OUT)/core-tool.lisp
	sed '$$d' bootstrap/native.lisp >> $(ARM_OUT)/core-tool.lisp
	cat compiler/emacs-core.lisp >> $(ARM_OUT)/core-tool.lisp
	$(ARM_OUT)/lispect build --arm64 $(ARM_OUT)/core-tool.lisp -o $@

# Regenerate the six optimized translation units in an isolated directory.
# Only the Emacs copy in a fresh CORE_WORK is ever rebuilt.
CORE_WORK ?= $(CURDIR)/target/emacs-core
CORE_GEN = $(CORE_WORK)/generated
CORE_TOOL = $(abspath $(ARM_OUT))/lispect-core
CORE_JOBS ?= 7
CORE_FILES = keyboard.c process.c xdisp.c macfont.m nsterm.m alloc.c
.PHONY: prepare-emacs-core test-emacs-core build-emacs-core check-emacs-apps benchmark-emacs-core
prepare-emacs-core: emacs-core
	@test -n "$(EMACS_SOURCE)" && test -d "$(EMACS_SOURCE)/src"
	cd "$(EMACS_SOURCE)/src" && shasum -a 256 -c "$(CURDIR)/bench/emacs/core/source.sha256"
	mkdir -p "$(CORE_GEN)"
	"$(CORE_TOOL)" translate "$(EMACS_SOURCE)/src" "$$(xcrun --show-sdk-path)/System/Library/Frameworks/AppKit.framework/Headers" > "$(CORE_GEN)/core.lisp"
	"$(CORE_TOOL)" header "$(CORE_GEN)/core.lisp" > "$(CORE_GEN)/lispect-core.h"
	"$(CORE_TOOL)" assembly "$(CORE_GEN)/core.lisp" > "$(CORE_GEN)/core.s"
	as -arch arm64 -o "$(CORE_GEN)/core.o" "$(CORE_GEN)/core.s"
	@set -e; for f in $(CORE_FILES); do \
	  "$(CORE_TOOL)" adapt "$(EMACS_SOURCE)/src" "$$f" > "$(CORE_GEN)/$$f"; \
	done

test-emacs-core: prepare-emacs-core
	sed '$$d' $(ARM_OUT)/core-tool.lisp > "$(CORE_WORK)/check.lisp"
	cat bench/emacs/core/check.lisp >> "$(CORE_WORK)/check.lisp"
	$(ARM_OUT)/lispect run "$(CORE_WORK)/check.lisp" "$(EMACS_SOURCE)/src" "$(CORE_GEN)" > "$(CORE_GEN)/check.m"
	cd "$(CORE_GEN)" && clang -arch arm64 -O2 check.m core.o -o check && ./check
	printf '%s\n' 'long span(long a, long b) { if (a>b) return a-b; return b-a; }' \
	  '- (NSInteger)sum:(NSInteger)x with:(NSInteger)y {return x+y;}' | "$(CORE_TOOL)" convert - > "$(CORE_WORK)/example.lisp"
	@test "$$({ cat "$(CORE_WORK)/example.lisp"; echo '(print (+ (lp_span -2 9) (lp_sum_with 10 21)))'; } | $(ARM_OUT)/lispect run -)" = 42
	@! printf 'int unsupported(int x){return unknown(x);}\n' | "$(CORE_TOOL)" convert - > /dev/null 2>&1

build-emacs-core: test-emacs-core
	@set -eu; work="$(abspath $(CORE_WORK))"; \
	test ! -e "$$work/src" && test ! -e "$$work/Standard.app" && test ! -e "$$work/Lispect.app" || \
	  { echo 'Choose a fresh CORE_WORK for a new build' >&2; exit 1; }; \
	export PATH="/opt/homebrew/opt/texinfo/bin:/opt/homebrew/bin:$$PATH"; \
	export SDKROOT="$$(xcrun --show-sdk-path)" HOMEBREW_NO_AUTO_UPDATE=1; \
	export CPPFLAGS="-I/opt/homebrew/include" LDFLAGS="-L/opt/homebrew/lib"; \
	cp -R "$(EMACS_SOURCE)" "$$work/src"; cd "$$work/src"; \
	./autogen.sh > ../autogen.log 2>&1; \
	./configure --with-ns --with-native-compilation=yes --with-tree-sitter --with-gnutls \
	  --prefix="$$work/prefix" CFLAGS=-O2 > ../configure.log 2>&1; \
	$(MAKE) -j$(CORE_JOBS) > ../build.log 2>&1; $(MAKE) install > ../install.log 2>&1; \
	cp -R nextstep/Emacs.app "$$work/Standard.app"; \
	for f in $(CORE_FILES) lispect-core.h; do cp "$$work/generated/$$f" "src/$$f"; done; \
	$(MAKE) -j$(CORE_JOBS) LD_SWITCH_SYSTEM="$$work/generated/core.o" > ../candidate.log 2>&1; \
	cp -R "$$work/Standard.app" "$$work/Lispect.app"; \
	cp src/emacs "$$work/Lispect.app/Contents/MacOS/Emacs"; \
	cp src/emacs.pdmp "$$work/Lispect.app/Contents/MacOS/libexec/Emacs.pdmp"; \
	for v in Standard Lispect; do \
	  codesign --force --deep --sign - "$$work/$$v.app"; \
	  codesign --verify --deep --strict "$$work/$$v.app"; \
	done

check-emacs-apps:
	@set -eu; export EMACS_SOURCE="$(EMACS_SOURCE)"; test -d "$$EMACS_SOURCE/test/src"; \
	for app in Standard Lispect; do \
	  exe="$(CORE_WORK)/$$app.app/Contents/MacOS/Emacs"; \
	  "$$exe" -Q --batch -l bench/emacs/core/stress.el; \
	  "$$exe" -Q --batch -l bench/emacs/core/ert.el > "$(CORE_WORK)/$$app.ert" 2>&1; \
	  tail -3 "$(CORE_WORK)/$$app.ert"; \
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
CL_IMAGE = compiler/sbcl/generated.lisp compiler/sbcl/runtime.lisp compiler/sbcl/host.lisp \
           compiler/sbcl/cross-char.lisp compiler/sbcl/characters.lisp compiler/sbcl/character-names.lisp compiler/sbcl/streams.lisp \
           compiler/sbcl/lists.lisp compiler/sbcl/native.lisp compiler/sbcl/compiler.lisp compiler/sbcl/arm64-fixup.lisp \
           compiler/sbcl/debug-var-io.lisp compiler/sbcl/debug-api.lisp \
           compiler/sbcl/fasl.lisp compiler/sbcl/numeric-fop.lisp compiler/sbcl/exact-fop.lisp compiler/sbcl/text-fop.lisp compiler/sbcl/fasl-objects.lisp compiler/sbcl/ucd-utf8.lisp \
           compiler/cl-state.lisp compiler/cl-reader.lisp compiler/cl-eval.lisp \
           compiler/cl-control.lisp compiler/cl-functions.lisp compiler/cl-data.lisp compiler/cl-generic.lisp \
           compiler/cl-objects.lisp compiler/sbcl/float.lisp compiler/sbcl/float-trap.lisp \
           runtime/sbcl/lanes.lisp compiler/sbcl/array.lisp compiler/sbcl/packed-array.lisp compiler/sbcl/function-names.lisp \
           compiler/sbcl/specializable-array.lisp compiler/sbcl/specializable-api.lisp \
           compiler/sbcl/structure-ctor.lisp compiler/sbcl/numeric-type.lisp compiler/sbcl/raw-slots.lisp compiler/sbcl/sharpm.lisp \
           compiler/sbcl/structure-fields.lisp compiler/sbcl/structure-io.lisp compiler/sbcl/structure-storage.lisp compiler/sbcl/instance.lisp compiler/sbcl/structure-api.lisp \
           compiler/sbcl/early-extensions.lisp compiler/sbcl/early-api.lisp compiler/sbcl/float-api.lisp \
           compiler/sbcl/cross-api.lisp compiler/sbcl/bignum-float.lisp compiler/sbcl/cross-float-reader.lisp \
           compiler/sbcl/cross-float.lisp compiler/sbcl/sxhash.lisp compiler/sbcl/hash-api.lisp \
           compiler/sbcl/irrat.lisp compiler/sbcl/complex.lisp compiler/cl-math.lisp \
           compiler/cl-symbols.lisp compiler/cl-sequences.lisp compiler/cl-format.lisp \
           compiler/cl-files.lisp
CL_DRIVER = $(ARM_OUT)/cl-driver
CL_HEAP = compiler/sbcl/arm64.tags runtime/sbcl/objects.lisp runtime/sbcl/gc.lisp runtime/sbcl/code.lisp runtime/sbcl/lanes.lisp runtime/sbcl/layout.lisp runtime/sbcl/packed.lisp runtime/sbcl/division.lisp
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
	sh tests/cl-image/restart-fasl.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-adapter.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-source.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-read.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-advance.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/retry-loads.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/work-session.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/static-capacity.sh "$(abspath $(CL_DRIVER))" "$(abspath $(ARM_OUT))/lispect" "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/private-depth.sh "$(abspath $(CL_DRIVER))" "$(abspath $(ARM_OUT))/lispect"
	$(ARM_OUT)/lispect run tests/cl-image.lisp "$(abspath $(ARM_OUT))/lispect-cl"
	LISPECT_CL_SMALL_HEAP=1 $(ARM_OUT)/lispect-cl --require-true tests/cl-image/native.cl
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
	sh tests/cl-image/character-input-position.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/octet-validation.sh "$(abspath $(ARM_OUT))/lispect-cl"
	sh tests/cl-image/runtime-indexed-load.sh "$(abspath $(CL_DRIVER))"
	sh tests/cl-image/runtime-state-access.sh "$(abspath $(CL_DRIVER))"
	sh tests/cl-image/runtime-triple-store.sh "$(abspath $(CL_DRIVER))"
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/compilation-unit.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/get-setf-expansion.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/copy-structure.cl
	$(ARM_OUT)/lispect-cl --require-true tests/cl-image/global-symbol-macro.cl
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
$(SBCL_TOOL): $(ARM_OUT)/lispect $(SOURCE) compiler/emacs-core.lisp compiler/sbcl/convert.lisp compiler/sbcl/unicode.lisp compiler/sbcl/program.lisp compiler/sbcl/unbox.lisp
	sed '$$d' $(SOURCE) > $(ARM_OUT)/sbcl-convert.lisp
	sed '/^(defun cc-rank /,$$d' compiler/emacs-core.lisp >> $(ARM_OUT)/sbcl-convert.lisp
	cat compiler/sbcl/unicode.lisp compiler/sbcl/program.lisp compiler/sbcl/unbox.lisp compiler/sbcl/convert.lisp >> $(ARM_OUT)/sbcl-convert.lisp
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

# Focused checks for the pinned SBCL sources. No ANSI suite runs here.
.PHONY: sbcl-port-map check-sbcl-map test-sbcl-early test-sbcl-host test-sbcl-views bootstrap-sbcl
SBCL_REV = deb779f4c2a8997a4d7aae4882e95cb90a718215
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
SBCL_UNIT_CASES = fields words cast arithmetic glue irrat complex magnitude \
                  ratio traps mask constructors rounding fit early bignum \
                  frint sxhash crosshash string-hash reader cross-reader cross-arithmetic cross-sqrt \
                  journal cross-round memo list type-fold type-macros names tree array array-types array-storage array-interval \
                  packed-lanes packed-integers packed-floats packed-fill fop-floats fop-vector fop-tags fop-record \
                  fixup-locs debug-string debug-macros arm64-branch arm64-fields fop-integer fop-rational fop-text fop-roundtrip \
                  xc-octets xc-registry structure-ctor raw-layout raw-slots numeric-type sharp-reader
SBCL_UNIT_TESTS = $(addprefix test-sbcl-unit-,$(SBCL_UNIT_CASES)) test-sbcl-unit-finite
.PHONY: $(SBCL_UNIT_TESTS) test-sbcl-float-functions
test-sbcl-float-functions: test-sbcl-unit-finite
$(SBCL_UNIT_TESTS): test-sbcl-unit-%:
	@set -eu; test -x "$(ARM_OUT)/lispect"; \
	probe=$$(mktemp "$(ARM_OUT)/sbcl-unit.XXXXXXXX"); \
	trap 'rm -f "$$probe"' EXIT; \
	awk 'FILENAME ~ /helpers[.]txt$$/ {for(i=1;i<=NF;i++) want[$$i]=1; next} /^\(defun / {keep=($$2 in want)} keep' \
	  tests/sbcl-unit/helpers.txt $(if $(filter fop-roundtrip,$*),tests/sbcl-unit/fop-helpers.txt) \
	  $(if $(filter raw-slots,$*),tests/sbcl-unit/raw-helpers.txt) $(if $(filter sharp-reader,$*),tests/sbcl-unit/sharp-helpers.txt) \
	  $(SOURCE) compiler/cl-state.lisp compiler/sbcl/generated.lisp \
	  compiler/sbcl/compiler.lisp compiler/sbcl/runtime.lisp compiler/sbcl/characters.lisp \
	  compiler/cl-reader.lisp compiler/cl-math.lisp compiler/cl-functions.lisp compiler/cl-data.lisp compiler/cl-generic.lisp compiler/cl-sequences.lisp \
	  compiler/sbcl/float-api.lisp compiler/sbcl/cross-api.lisp compiler/sbcl/fasl.lisp compiler/sbcl/fasl-objects.lisp > "$$probe"; \
	cat $(DIALECT_RUNTIME) runtime/sbcl/lanes.lisp compiler/sbcl/float.lisp compiler/sbcl/float-trap.lisp \
	  compiler/sbcl/bignum-float.lisp compiler/sbcl/cross-float-reader.lisp compiler/sbcl/cross-float.lisp \
	  compiler/sbcl/sxhash.lisp compiler/sbcl/irrat.lisp compiler/sbcl/complex.lisp \
	  compiler/sbcl/array.lisp compiler/sbcl/specializable-array.lisp compiler/sbcl/structure-ctor.lisp \
	  $(if $(filter raw-layout raw-slots numeric-type,$*),compiler/sbcl/numeric-type.lisp compiler/sbcl/raw-slots.lisp) \
	  compiler/sbcl/function-names.lisp compiler/sbcl/early-extensions.lisp compiler/sbcl/numeric-fop.lisp compiler/sbcl/exact-fop.lisp compiler/sbcl/text-fop.lisp compiler/sbcl/debug-var-io.lisp compiler/sbcl/arm64-fixup.lisp tests/sbcl-unit/state.lisp \
	  $(if $(filter sharp-reader,$*),compiler/sbcl/sharpm.lisp compiler/sbcl/character-names.lisp) \
	  $(if $(filter raw-slots,$*),compiler/sbcl/structure-fields.lisp compiler/sbcl/structure-io.lisp compiler/sbcl/structure-storage.lisp compiler/sbcl/instance.lisp) \
	  $(if $(filter finite,$*),tests/sbcl-float.lisp,tests/sbcl-unit/$*.lisp) >> "$$probe"; \
	"$(ARM_OUT)/lispect" run "$$probe"
.PHONY: test-sbcl-cross-char test-sbcl-char-order
test-sbcl-cross-char test-sbcl-char-order: test-sbcl-%:
	@set -eu; test -x "$(ARM_OUT)/lispect"; \
	probe=$$(mktemp "$(ARM_OUT)/character.XXXXXXXX"); \
	trap 'rm -f "$$probe"' EXIT; \
	awk '/^\(defun / {keep=($$2 ~ /^(iv-num|one|two|add|get|pos|ci-type-error|ci-ok|ci-exit|ci-nil|ci-error|dt-max|dt-min|missing|found|lookup|ci-get|ci-put|ci-find|ci-table|ci-bucket|sp-hmix|sp-code-case|sp-equal-char-code|sp-two-char-equal|sp-char-range|sp-range|sp-field-at|sp-relation|sp-compare-codes|ci-null)$$/)} keep' \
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
	cd "$$run/src"; \
	sh make.sh --prefix="$$run/prefix" --xc-host="$$run/lispect-cl --stdin --trace --build-root=$$run/src --step-limit=$(SBCL_HOST_STEP_LIMIT)" >"$$run/build.log" 2>&1 || \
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

SBCL_ARM64_TREE ?= $(SBCL_WORK)/configured
SBCL_ARM64_IMAGE ?= $(abspath $(ARM_OUT)/lispect-cl)
.PHONY: sbcl-arm64-group
# Use an isolated checkpoint copy. The upstream math journal is writable.
sbcl-arm64-group:
	@test -n "$(SBCL_ARM64_PREFIX)" && test -n "$(SBCL_ARM64_END)"
	sh tools/sbcl-direct.sh "$(SBCL_ARM64_TREE)" "$(SBCL_ARM64_IMAGE)" "$(abspath $(ARM_OUT))/lispect" "$(SBCL_ARM64_PREFIX)" "$(SBCL_ARM64_END)" "$(SBCL_ARM64_MODE)" "$(SBCL_ARM64_RECHECK)"
