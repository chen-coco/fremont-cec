#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Build the minimal Steam Machine playback profile from unmodified cecd sources."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tomllib

ROOT = Path(__file__).resolve().parent
SOURCES = ROOT / "sources"
INPUTS = {
    "cecd-src.tar": "196b20a55dbcd3361ed67f92130058bd7a48d98e7a3dd3a50379e706f7e1e6ad",
    "cecd-0.3.0-2.src.tar.gz": "17cbf7826e1596a5b68f7b6112cd08325455c91f5c81cea67d7c139f9f09d00f",
}


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def prepare(dst, orig, pkg, vendor, expected):
    folder = dst.parent / vendor
    folder.mkdir()
    with tarfile.open(SOURCES / (orig + "-src.tar")) as tree:
        tree.extractall(dst, filter="data")
    crates = [p for p in tomllib.loads((dst / "Cargo.lock").read_text())["package"]
              if "checksum" in p]
    require(len(crates) == expected, "Unexpected package count")
    with tarfile.open(SOURCES / pkg) as archive:
        files = {Path(e.name).name: e for e in archive if e.isfile() and e.name.endswith(".tar.gz")}
        require(len(files) == expected, "Missing source archives")
        byname = {p["name"] + "-" + p["version"]: p for p in crates}
        for filename, member in files.items():
            name = filename.removesuffix(".tar.gz")
            crate = byname[name]
            raw = archive.extractfile(member).read()
            require(hashlib.sha256(raw).hexdigest() == crate["checksum"], "Changed crate " + name)
            with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as tgz:
                for entry in tgz:
                    require(entry.name.split("/")[0] == name and (entry.isfile() or entry.isdir()),
                            "Unexpected archive member " + entry.name)
                tgz.extractall(folder, filter="data")
            entry = folder / name
            hashes = {p.relative_to(entry).as_posix(): digest(p) for p in entry.rglob("*")
                      if p.is_file() and p.name != ".cargo-checksum.json"}
            (entry / ".cargo-checksum.json").write_text(
                json.dumps({"files": hashes, "package": crate["checksum"]}))
    (dst / ".cargo").mkdir()
    (dst / ".cargo/config.toml").write_text(
        '[source.crates-io]\nreplace-with = "vendored"\n[source.vendored]\n'
        f'directory = "../{vendor}"\n[net]\noffline = true\n')
    print("Verified", expected, "crates for", orig, flush=True)


def run(cwd, *args):
    subprocess.run(args, cwd=cwd, check=True)


def main():
    opts = argparse.ArgumentParser(description=__doc__)
    opts.add_argument("out", type=Path, help="New build directory")
    opts.add_argument("--prepare-only", action="store_true")
    ns = opts.parse_args()
    require(sys.platform.startswith("linux") and os.geteuid() != 0, "Build as an ordinary Linux user")
    os.umask(0o077)
    out = ns.out.resolve()
    for f, checksum in INPUTS.items():
        require(digest(SOURCES / f) == checksum, "Unexpected input " + f)
    patch = ROOT / "cec14-no-vendor.patch"
    require(digest(patch) == "9e134c0addcbab7d867d469c20cd84b7a5ac20bf1ddf0e8cca6adc66776154dd",
            "Unexpected patch")
    out.mkdir()
    src = out / "src"
    src.mkdir()
    prepare(src, "cecd", "cecd-0.3.0-2.src.tar.gz", "crates", 154)
    run(src, "git", "apply", "--no-index", str(patch))
    with tarfile.open(SOURCES / "cecd-src.tar") as tree:
        changed = [e.name for e in tree if e.isfile() and
                   (src / e.name).read_bytes() != tree.extractfile(e).read()]
    require(changed == ["linux-cec/src/device.rs"], "Unexpected source changes")
    print("Changed", changed[0], flush=True)
    if ns.prepare_only:
        return
    os.environ.update(CARGO_TARGET_DIR=str(out / "target"), CARGO_NET_OFFLINE="true",
                      CARGO_PROFILE_RELEASE_LTO="off", CARGO_BUILD_JOBS="4",
                      CARGO_HOME=str(out / "cargo"))
    os.environ["RUSTFLAGS"] = "--remap-path-prefix=" + str(out) + "=/build/min-cec14"
    run(src, "cargo", "build", "--release", "--frozen", "-p", "cecd")
    run(src, "cargo", "test", "--release", "--frozen", "-p", "linux-cec", "--lib")
    run(src, "cargo", "test", "--release", "--frozen", "-p", "cecd", "--", "--test-threads=3")
    print("cecd", digest(out / "target/release/cecd"), flush=True)


if __name__ == "__main__":
    main()
