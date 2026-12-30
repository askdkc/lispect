# GNU Emacs 31.1.90 source port

This directory carries the editable Darwin ARM64 Lispect translation of the configured GNU Emacs 31.1.90 native sources. The translation was retained on 2026-12-30. Copyright and license notices for the upstream files appear in [NOTICES](NOTICES) and [COPYING](COPYING). The Lispect compiler's MIT license does not relicense the Emacs sources. Keep these files together.

The `units` file associates each Lispect module with its original source path and SHA-256 digest of the translated text. `sources` identifies the matching C, Objective-C, included implementation files and headers. The compiler verifies both sides before building an upstream checkout. The native profile uses the NS frontend without D-Bus. The handwritten allocator, primitive, closure and sorting inputs reside under `emacs/` and `compiler/` in the Lispect tree.

The module dialect records types, operations, storage layouts, ABI attributes and control flow. The ARM64 backend checks and lowers these forms anew on a cache miss. Machine code, link products, bytecode, ELNs and dumps are excluded. Occurrences of legacy intrinsic names identify operations implemented by the Lispect backend.

The `tables` directory holds the character maps and four source modules needed before the first dump. The `info` directory holds the corresponding compressed Info manuals and directory index. Their generated data is reusable only for matching input digests in `tables.sources` and `info.sources`. Images are read from the supplied source tree. Preserve the notices and documentation licenses in these files. The remaining generated Lisp sources are built using the newly linked program.

`libraries` records the development machine's runtime inputs. The local macOS release packer resolves the transitive library set and carries the notices in `emacs-libs/licenses/`. The installed compiler uses loader-relative references. To edit an application module, export a separate project with `lispect compile . --emit-lispect ../emacs-project`. Keep this directory and its input digests matched.
