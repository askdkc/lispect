.PHONY: bootstrap selfhost test test-hosted
OUT ?= target/selfhost
HOST ?= $(OUT)/lispect
SOURCE = compiler/lispect.lisp
export LISPECT_RUNTIME_DIR := $(CURDIR)/compiler

ARM_OUT ?= target/arm64
ARM_HOST ?= $(ARM_OUT)/lispect
BOOT_HOST ?=
NATIVE_INPUTS = bootstrap/build.lisp bootstrap/native.lisp $(wildcard runtime/*.lisp) \
                compiler/dialects.lisp compiler/dialect-types.lisp compiler/dialect-runtime.lisp \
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
               tests/translation.lisp tests/reasoning.lisp tests/backends.lisp tests/suite.lisp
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
$(OUT)/proof/dialects.lisp: compiler/dialects.lisp compiler/dialect-types.lisp compiler/dialect-runtime.lisp Makefile
	mkdir -p $(OUT)/proof
	cat compiler/dialects.lisp compiler/dialect-types.lisp > $@
	echo '(defun dialect-runtime () str "' >> $@
	sed 's/\\/\\\\/g;s/"/\\"/g' compiler/dialect-runtime.lisp >> $@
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
