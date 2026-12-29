#!/usr/bin/env python3
"""Publish a locally pushed Lispect tag from the signing Mac."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

REPO = "askdkc/lispect"
TAG = re.compile(r"v[0-9]+\.[0-9]+\.[0-9]+")
TOOLS = Path(__file__).resolve().parent
NOTES = ("The macOS ARM64 CLI was signed on the release Mac with the CLICKEYS Inc. "
         "Developer ID Application certificate and a secure timestamp. "
         "Apple notarization is separate. Windows binaries are unsigned. "
         "SHA-256 checksums are included for all three archives.")


def run(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def api(path):
    return json.loads(run("gh", "api", f"repos/{REPO}/{path}"))


def release(tag):
    p = subprocess.run(["gh", "release", "view", tag, "-R", REPO, "--json",
                        "id,isDraft,tagName,assets"], text=True, capture_output=True)
    if p.returncode:
        if p.stderr.strip().lower() == "release not found":
            return None
        raise RuntimeError(p.stderr.strip())
    data = json.loads(p.stdout)
    if data["tagName"] != tag:
        raise ValueError("Release tag changed")
    return data


def require(condition, message):
    if not condition:
        raise ValueError(message)


def enqueue(state, url, lines):
    # A remote workflow or a fetched tag alone must never authorize signing.
    if url not in (f"git@github.com:{REPO}.git", f"ssh://git@github.com/{REPO}.git",
                   f"https://github.com/{REPO}.git", f"https://github.com/{REPO}"):
        return
    for line in lines:
        local, oid, remote, old = line.split()
        tag = remote.removeprefix("refs/tags/")
        if (not TAG.fullmatch(tag) or local != remote or remote != "refs/tags/" + tag
                or old != "0" * 40 or not re.fullmatch("[0-9a-f]{40}", oid)):
            continue
        path = state / "pending" / tag
        if path.exists():
            require(path.read_text().strip() == oid, f"Different tag already queued: {tag}")
            continue
        require(not (state / "done" / tag).exists(), f"Already published: {tag}")
        with tempfile.NamedTemporaryFile("w", dir=state, delete=False) as tmp:
            tmp.write(oid + "\n")
        os.replace(tmp.name, path)
        print(f"Lispect: queued {tag} for local signing after push", file=sys.stderr)


def check_remote(tag, commit):
    require(api(f"commits/{tag}")["sha"] == commit, "Remote tag changed")
    require(api(f"compare/{commit}...main?per_page=1")["status"] in ("identical", "ahead"),
            "Tag is not on main")


def verified_run(tag, commit):
    jobs = api(f"actions/workflows/release.yml/runs?head_sha={commit}&event=push")
    for item in jobs["workflow_runs"]:
        if item["head_branch"] != tag or item["head_sha"] != commit:
            continue
        steps = api(f"actions/runs/{item['id']}/jobs?per_page=100")["jobs"]
        if any(j["name"] == "verify" and j["conclusion"] == "success" for j in steps):
            return str(item["id"])
    return None


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_pair(path):
    sidecar = path.with_name(path.name + ".sha256")
    require(path.is_file() and path.stat().st_size and not path.is_symlink()
            and sidecar.is_file() and not sidecar.is_symlink()
            and sidecar.read_bytes() == f"{digest(path)}  {path.name}\n".encode(),
            f"Invalid release pair: {path.name}")
    return [path, sidecar]


def check_mac(tag, archive, work):
    with tempfile.TemporaryDirectory(dir=work) as scratch:
        cli = Path(scratch) / "lispect"
        subprocess.run([TOOLS / "check-signed-archive.sh", tag, archive, cli], check=True)
    return check_pair(archive)


def sign(git, tag, commit, work):
    name = f"lispect-{tag[1:]}-macos-arm64"
    folder = work / "signed"
    archive = folder / (name + ".tar.gz")
    if not folder.exists():
        # Build only from the locally pushed commit. No remote checkout and
        # no CI-supplied executable runs on the Developer ID signing host.
        with tempfile.TemporaryDirectory(dir=work) as tmp:
            src = Path(tmp)
            subprocess.run([*git, "archive", "--format=tar", "-o", src / "src.tar", commit], check=True)
            subprocess.run(["tar", "-xf", "src.tar"], cwd=src, check=True)
            subprocess.run(["make", "arm64"], cwd=src, check=True)
            require(run(src / "target/arm64/lispect", "--version") == "lispect " + tag[1:],
                    "Tag and CLI versions differ")
            subprocess.run(["tools/release-arm64.sh"], cwd=src, check=True)
            pair = check_mac(tag, src / "target/release-arm64" / archive.name, work)
            out = src / "signed"
            out.mkdir()
            for path in pair:
                path.rename(out / path.name)
            out.rename(folder)
    return check_mac(tag, archive, work)


def upload_missing(tag, remote, paths):
    assets = {a["name"]: a["digest"] for a in remote["assets"]}
    missing = []
    for path in paths:
        if path.name in assets:
            require(assets[path.name] == "sha256:" + digest(path),
                    f"Refusing to replace existing asset: {path.name}")
        else:
            missing.append(path)
    if missing:
        subprocess.run(["gh", "release", "upload", tag, "-R", REPO, *missing], check=True)


def verify_download(tag, paths, work):
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        args = ["gh", "release", "download", tag, "-R", REPO, "--dir", tmp]
        for path in paths:
            args.extend(["--pattern", path.name])
        subprocess.run(args, check=True)
        for path in paths:
            require(digest(Path(tmp) / path.name) == digest(path), f"Download mismatch: {path.name}")
        check_mac(tag, Path(tmp) / paths[0].name, work)


def publish(tag, commit, work, mac, run_id):
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        files = list(mac)
        for platform, ext in (("linux-x86_64", "tar.gz"), ("windows-x86_64", "zip")):
            subprocess.run(["gh", "run", "download", run_id, "-R", REPO,
                            "-n", "binary-" + platform, "--dir", tmp], check=True)
            files.extend(check_pair(Path(tmp) / f"lispect-{tag[1:]}-{platform}.{ext}"))
        check_remote(tag, commit)
        remote = release(tag)
        receipt = work / "draft-id"
        if remote is None:
            subprocess.run(["gh", "release", "create", tag, "-R", REPO, "--draft", "--verify-tag",
                            "--title", "Lispect " + tag[1:], "--generate-notes", "--notes", NOTES], check=True)
            remote = release(tag)
            require(remote and remote["isDraft"], "Expected a draft")
            receipt.write_text(remote["id"])
        if remote["isDraft"]:
            require(receipt.is_file() and receipt.read_text() == remote["id"],
                    "Refusing to publish a draft created elsewhere")
        upload_missing(tag, remote, files)
        if remote["isDraft"]:
            verify_download(tag, files, work)
            check_remote(tag, commit)
            current = release(tag)
            require(current["id"] == remote["id"] and current["isDraft"], "Draft changed")
            require({a["name"]: a["digest"] for a in current["assets"]} ==
                    {p.name: "sha256:" + digest(p) for p in files}, "Unexpected draft assets")
            subprocess.run(["gh", "release", "edit", tag, "-R", REPO, "--draft=false"], check=True)
        verify_download(tag, files, work)
        require(not release(tag)["isDraft"], "Release is still a draft")


def process(state, git, path):
    tag = path.name
    require(TAG.fullmatch(tag), "Invalid tag")
    ref = "refs/tags/" + tag
    oid = path.read_text().strip()
    require(run(*git, "rev-parse", "--verify", ref) == oid, "Local tag changed")
    commit = run(*git, "rev-parse", "--verify", ref + "^{commit}")
    require(re.fullmatch("[0-9a-f]{40}", commit), "Invalid commit")
    run_id = verified_run(tag, commit)
    if not run_id:
        print(f"{tag}: waiting for successful release checks")
        return
    check_remote(tag, commit)
    work = state / "builds" / tag / commit
    work.mkdir(parents=True, exist_ok=True)
    mac = sign(git, tag, commit, work)
    publish(tag, commit, work, mac, run_id)
    path.replace(state / "done" / tag)
    print(f"{tag}: published and verified {digest(mac[0])}")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("state", type=Path)
    parser.add_argument("--push-url")
    args = parser.parse_args()
    state = args.state.resolve()
    if args.push_url:
        enqueue(state, args.push_url, sys.stdin)
        return
    if not any((state / "pending").glob("v*")):
        return
    git = ["git", "--git-dir=" + (state / "git-dir").read_text().strip()]
    with (state / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        failed = False
        for path in sorted((state / "pending").glob("v*")):
            try:
                print(time.ctime(), path.name, flush=True)
                process(state, git, path)
            except Exception as error:
                failed = True
                print(f"{path.name}: {error}", file=sys.stderr)
        if failed:
            raise SystemExit(1)


if __name__ == "__main__":
    main()
