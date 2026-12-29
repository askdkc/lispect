"""Exercise tag selection, retries and publication without changing GitHub."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import hashlib
import runpy
import subprocess

root = Path(__file__).resolve().parents[1]
agent = runpy.run_path(str(root / "tools/local-release.py"))
ns = agent["publish"].__globals__
tag, commit = "v1.2.3", "a" * 40
url = "git@github.com:askdkc/lispect.git"
line = f"refs/tags/{tag} {commit} refs/tags/{tag} " + "0" * 40


def rejects(call):
    try:
        call()
    except ValueError:
        return
    raise AssertionError("expected rejection")


def pair(folder, name):
    path = folder / ("lispect-1.2.3-" + name)
    path.write_bytes(name.encode())
    checksum = path.with_name(path.name + ".sha256")
    checksum.write_text(f"{agent['digest'](path)}  {path.name}\n")
    return [path, checksum]


def remote(_tag):
    if not state:
        return None
    return dict(state, assets=[dict(name=k, digest="sha256:" + hashlib.sha256(v).hexdigest())
                               for k, v in assets.items()])


def gh(args, **opts):
    assert "--clobber" not in args
    op = args[1:3]
    events.append(tuple(op))
    if op == ["run", "download"]:
        name = args[args.index("-n")+1]
        assert name in ("binary-linux-x86_64", "binary-windows-x86_64")
        pair(Path(args[-1]), name[7:] + (".zip" if "windows" in name else ".tar.gz"))
    elif op == ["release", "create"]:
        assert "--draft" in args and not state
        state.update(id="ours", isDraft=True)
    elif op == ["release", "upload"]:
        for path in args[args.index("-R")+2:]:
            assert path.name not in assets
            assets[path.name] = path.read_bytes()
            if stop and len(assets) == 2:
                raise OSError("simulated disconnect")
    elif op == ["release", "download"]:
        for name, data in assets.items():
            (Path(args[args.index("--dir")+1]) / name).write_bytes(data)
    elif op == ["release", "edit"]:
        assert len(assets) == 6 and state["isDraft"]
        assert "--draft=false" in args and ("release", "download") in events
        state["isDraft"] = False
    else:
        raise AssertionError(args)


with TemporaryDirectory() as directory:
    w = Path(directory)
    (w / "pending").mkdir()
    (w / "done").mkdir()
    path = w / "pending" / tag
    agent["enqueue"](w, "git@github.com:other/repo.git", [line])
    agent["enqueue"](w, url, [line.replace("refs/tags", "refs/heads"),
                              line.replace(tag, "v1.2-dev"), line.replace("0"*40, "f"*40)])
    assert not path.exists()
    agent["enqueue"](w, url, [line, line])
    assert path.read_text().strip() == commit
    rejects(lambda: agent["enqueue"](w, url, [line.replace(commit, "b"*40)]))
    mac = pair(w, "macos-arm64.tar.gz")
    assets, state, events = {}, {}, []
    with patch.dict(ns, run=lambda *a: commit, verified_run=lambda *_: None,
                    sign=lambda *_: (_ for _ in ()).throw(AssertionError("early signature"))):
        agent["process"](w, ["git"], path)
        assert path.exists()
    with patch.dict(ns, run=lambda *a: commit, verified_run=lambda *_: "123",
                    check_remote=lambda *_: None, release=remote, sign=lambda *_: mac,
                    check_mac=lambda t, p, _: agent["check_pair"](p)), patch("subprocess.run", gh):
        stop = True
        try:
            agent["process"](w, ["git"], path)
        except OSError:
            assert path.exists() and state["isDraft"] and len(assets) == 2
        else:
            raise AssertionError("missed failure")
        stop = False
        state["id"] = "someone-else"
        rejects(lambda: agent["process"](w, ["git"], path))
        state["id"] = "ours"
        assets[mac[0].name] = b"wrong"
        rejects(lambda: agent["process"](w, ["git"], path))
        assets[mac[0].name] = mac[0].read_bytes()
        agent["process"](w, ["git"], path)
        assert (w / "done" / tag).exists() and not state["isDraft"]
        assert events.count(("release", "create")) == events.count(("release", "edit")) == 1
        assert events.count(("release", "download")) == 2
        events.clear()
        agent["publish"](tag, commit, w, mac, "123")
        assert ("release", "upload") not in events
        assert ("release", "edit") not in events
    mac[1].write_text("invalid")
    rejects(lambda: agent["check_pair"](mac[0]))
print("Local tag, CI, draft, checksum, partial upload and idempotent retry checks passed")
