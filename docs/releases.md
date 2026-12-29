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

Install Z3 for verification. CI builds the macOS preview for testing only.
The release Mac builds and signs its own archive. Windows executables are unsigned.

## Publish from the signing Mac

The one-time setup requires Apple silicon, GitHub CLI access to
`askdkc/lispect` with release permissions, and the CLICKEYS Developer ID
Application certificate in the local keychain. Run this command from the
checkout used to push tags. Run it again after updating the agent tools.

```sh
python3 -B tools/install-release-agent.py
```

1. Update the CLI, REPL and related version strings. Test and commit.
2. Push the main branch and a new version tag from this clone. For example,
   after setting `version` to a new value such as `0.15.0`, run
   `git tag -a "v$version" -m "Lispect $version"` and
   `git push --atomic origin HEAD:main "refs/tags/v$version"`.
3. Leave the Mac logged in with its signing keychain unlocked. The local
   pre-push hook queues the tag. A user LaunchAgent checks pending tags
   every two minutes and at login. Ordinary pushes do not create work.
   A fetched tag or a push from another clone does not authorize signing.

The agent checks the exact local tag object, the remote commit, ancestry
on main and the matching tag push's successful Actions verification.
It builds in isolation with `make arm64` and `tools/release-arm64.sh`.
It verifies the Apple certificate chain, team, timestamp, hardened runtime
and CLI version. The private key stays in the Mac keychain.

Only the Linux and Windows artifacts come from GitHub Actions. The Mac
uploads three archives and three SHA-256 files to a draft, downloads
them again, compares all six files and checks the Mac signature before
publishing. It repeats the download checks on the public release.
A retry reuses the signed archive and only uploads missing files.
Any conflicting asset or unrelated draft stops publication.

### Check or retry a release

```sh
state="$HOME/.local/share/lispect/release-agent"
tail -50 "$state/release.log"
ls "$state/pending" "$state/done"
launchctl kickstart "gui/$(id -u)/com.github.askdkc.lispect.release"
```

A failed push cannot publish a missing remote tag. Remove its pending
file if you abandon the tag. For failed CI jobs, rerun the failed jobs
on the same tag push. Artifacts expire after seven days. If the keychain
is locked, unlock it and let the job retry. The agent retains its archive
under `builds/TAG/COMMIT/signed` to avoid signing again after a partial upload.
To disable the agent run `launchctl bootout "gui/$(id -u)/com.github.askdkc.lispect.release"`,
then remove the corresponding user LaunchAgent plist and the Lispect
pre-push hook in the clone's shared Git hooks directory.

## Test a release

Use **Run workflow** on **Release binaries** to run build checks without
publishing. The `ci/release-binaries` branch also runs build-only checks.
The signing job ignores manual runs and branch pushes.

## Manual recovery and optional Apple notarization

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

For optional submissions from GitHub, configure the `macos-signing`
environment with `NOTARY_KEY_BASE64`, `NOTARY_KEY_ID` and, for team keys,
`NOTARY_ISSUER_ID`. The manual workflow only checks or submits the already
published binary. It has read-only permissions and cannot replace assets.
Publication does not wait for Apple notarization.

## Verify a download

Download the archive and its matching `.sha256` file into the same
folder. On Linux, run `sha256sum -c FILE.sha256`. On macOS, run
`shasum -a 256 -c FILE.sha256`. Replace `FILE` with the full archive
name. On Windows, compare the hash from `Get-FileHash FILE -Algorithm SHA256`
to the first field in the checksum file.
