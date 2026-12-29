# Publishing Lispect binaries

[Release binaries](https://github.com/askdkc/lispect/actions/workflows/release.yml)
builds the compiler from one revision on GitHub-hosted runners.
The macOS preview job uses the native Lispect ARM64 encoder, Clang and the Mach-O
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

Install Z3 for verification. The macOS preview keeps its ad hoc signature.
The automatic publication job uses only the separate Developer ID signed
archive after Apple accepts it. Windows executables are unsigned.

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

## Sign on a Mac without exporting the signing key

Use the Mac with the CLICKEYS Inc. Developer ID Application identity.
From the current checkout, build an isolated copy of a trusted local tag.
For example, run `tools/signed-macos-asset.sh v0.12.0`. The command checks
the signing chain, team, timestamp, hardened runtime, version and bundled
source. The archive and its checksum are in `target/developer-id/v0.12.0/`.
The standard name stays `lispect-0.12.0-macos-arm64.tar.gz`.

For a release missing both macOS files, append `--upload` to the command.
It reuses the local signed archive and refuses to overwrite existing
assets. The signed v0.12.0 files are already published. The original
ad hoc archive has the suffix `-adhoc.tar.gz`.

To notarize that signed file from GitHub, open
[Notarize macOS](https://github.com/askdkc/lispect/actions/workflows/notarize-macos.yml)
on **main**, enter the tag and leave **verify_only** checked for a
signature check. Uncheck it to send the signed CLI to Apple. The workflow
reads only the published macOS archive and its checksum, never executes
the downloaded CLI, and needs no Developer ID private key. The tag must
be reachable from main.

Alternatively, use an existing local notarytool keychain profile with
`LISPECT_NOTARY_PROFILE=PROFILE tools/notarize-macos.sh /path/to/lispect`
on the exact extracted Developer ID signed binary. The CLI is submitted
inside a temporary ZIP. Apple issues an online ticket for standalone
binaries. Tickets cannot be stapled to the raw executable or tarball.
The workflow requires an Accepted response, an online ticket check
and an unchanged executable digest. See [Apple’s notarization guide](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

## GitHub signing environment

Use the `macos-signing` environment with required reviewers and deployment
rules for main and trusted version tags. Only set secrets through GitHub's
environment settings or `gh secret set --env macos-signing`. Never put
private keys in this checkout, workflow inputs or logs.

| Environment secret | Use |
| --- | --- |
| `NOTARY_KEY_BASE64` | Base64 of the App Store Connect API private key (.p8) |
| `NOTARY_KEY_ID` | API key ID |
| `NOTARY_ISSUER_ID` | Required for a team API key, omit for an individual key |
| `MACOS_P12_BASE64` | Hosted signing only, base64 of a password-protected .p12 with one Developer ID Application identity |
| `MACOS_P12_PASSWORD` | Hosted signing only, password for that .p12 |

Local signing and verification require neither P12 secret. For fully
automated releases, the macOS runner builds the tagged compiler before
importing the signing identity into a temporary keychain, removes the
keychain after signing, and submits the signed executable to Apple.
The publication job stops if credentials are missing or any check fails.
Preview builds require no secrets. No job exports keys from a developer Mac.

## Publish a new version

1. Update the version string in the CLI and REPL banner in
   `compiler/lispect.lisp`. Commit and test the release revision.
2. Create and push a new tag of the form `vX.Y.Z` on that revision.
   With hosted signing configured, pushing this tag starts a **public release** automatically.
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
