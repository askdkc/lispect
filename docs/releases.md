# Publishing Lispect binaries

[Release binaries](https://github.com/askdkc/lispect/actions/workflows/release.yml)
builds the compiler from one revision on GitHub-hosted runners.
The macOS job uses the native Lispect ARM64 encoder, Clang and the Mach-O
linker on Ubuntu. It verifies the linked program against the emitted
words, then runs the extracted ARM64 compiler through Lispect Rosetta.
For a native build and Apple codesign checks, select **native_macos**
when starting a manual run.
Each archive contains a README, the compiler source, the runtime headers
and the license. The x86-64 releases also include the Rosetta runner.

| Platform | File for version X.Y.Z | Runtime requirements |
| --- | --- | --- |
| macOS ARM64 | `lispect-X.Y.Z-macos-arm64.tar.gz` | Apple silicon, macOS 13 or later |
| Windows x86-64 | `lispect-X.Y.Z-windows-x86_64.zip` | Windows 10 (1803+) or 11, Zig for compilation |
| Linux x86-64 | `lispect-X.Y.Z-linux-x86_64.tar.gz` | Clang for compilation, use the included `bin/lispect` launcher |

Install Z3 for verification. GitHub-hosted macOS builds use an ad hoc
signature and are not notarized. The local `tools/release-arm64.sh`
command still requires a Developer ID certificate by default. Windows
executables are unsigned.

## Test a release

In Actions, select **Release binaries**, then **Run workflow**. Select
the branch and leave **publish** unchecked. Download the three
`binary-*` artifacts from the run summary within seven days. Unpack
the Actions artifacts to find the archives and their SHA-256 sidecars.
A push to `ci/release-binaries` runs the same build-only checks.

The platform jobs rebuild the compiler, extract the archives and run
the included executables. The verification job requires all three
archives, matching version numbers and valid checksums. It rejects a
tag that differs from the version reported by `lispect --version`.

## Publish a new version

1. Update the version string in the CLI and REPL banner in
   `compiler/lispect.lisp`. Commit and test the release revision.
2. Create and push a new tag of the form `vX.Y.Z` on that revision.
   Pushing this tag starts a **public release** automatically.
3. Check the Actions summary and the [release page](https://github.com/askdkc/lispect/releases)
   for the three archives and three corresponding `.sha256` files.

Only the publish job has `contents: write`. It uses the repository's
built-in GitHub token. No personal access token is needed. The workflow
does not create tags or overwrite an existing release. To retry after
a failed build, rerun the failed jobs, or manually dispatch the workflow
for the existing tag with **publish** checked. A tag must already contain
the workflow. For an incorrect published release, ship a new version.

## Verify a download

Download the archive and its matching `.sha256` file into the same
folder. On Linux, run `sha256sum -c FILE.sha256`. On macOS, run
`shasum -a 256 -c FILE.sha256`. Replace `FILE` with the full archive
name. On Windows, compare the hash from `Get-FileHash FILE -Algorithm SHA256`
to the first field in the checksum file.
