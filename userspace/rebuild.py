#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Prepare the exact patched sources in a fresh directory and build offline on Linux."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tomllib

ROOT = Path(__file__).resolve().parent
SOURCES = ROOT / "sources"
INPUTS = {
    "cecd-src.tar": "196b20a55dbcd3361ed67f92130058bd7a48d98e7a3dd3a50379e706f7e1e6ad",
    "audio-src.tar": "bae7e9632dc1872bd09fd5c7934979e4b3dc5ee49a2417589577393bebc4a986",
    "cecd-0.3.0-2.src.tar.gz": "17cbf7826e1596a5b68f7b6112cd08325455c91f5c81cea67d7c139f9f09d00f",
    "cec-audio-control-0.1.0-7.src.tar.gz":
        "d4cce1c98dfeb5c542038d5c7236f6a8e5faa41597b962d99e931cbd40a58330",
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
    opts.add_argument("out", type=Path, help="New, empty build path")
    opts.add_argument("--prepare-only", action="store_true")
    ns = opts.parse_args()
    require(sys.platform.startswith("linux") and os.geteuid() != 0, "Build as a non-root Linux user")
    os.umask(0o077)
    out = ns.out.resolve()
    for f, checksum in INPUTS.items():
        require(digest(SOURCES / f) == checksum, "Unexpected input " + f)
    out.mkdir()
    src, audio = out / "src", out / "audio"
    src.mkdir()
    audio.mkdir()
    prepare(src, "cecd", "cecd-0.3.0-2.src.tar.gz", "crates", 154)
    prepare(audio, "audio", "cec-audio-control-0.1.0-7.src.tar.gz", "acr", 145)
    run(src, "git", "apply", "--no-index", str(ROOT / "device.patch"))
    run(src, "git", "apply", "--no-index", str(ROOT / "compat.patch"))
    run(src, "git", "apply", "--no-index", str(ROOT / "routing.patch"))
    shutil.copyfile(ROOT / "fremont.rs", src / "cecd/src/fremont.rs")
    shutil.copyfile(ROOT / "audio.rs", audio / "src/cec.rs")
    code = audio / "src/main.rs"
    line = "        _ = cec_device.poll_audio_status() => {},\n"
    text = code.read_text()
    require(text.count(line) == 1, "Unexpected audio source")
    code.write_text(text.replace(line, ""))
    run(src, "rustfmt", "--edition", "2021", "cecd/src/fremont.rs")
    run(audio, "rustfmt", "--edition", "2024", "src/cec.rs")
    if ns.prepare_only:
        return
    os.environ.update(CARGO_TARGET_DIR=str(out / "target"), CARGO_NET_OFFLINE="true",
                      CARGO_PROFILE_RELEASE_LTO="off", CARGO_BUILD_JOBS="4",
                      CARGO_HOME=str(out / "cargo"))
    os.environ["RUSTFLAGS"] = "--remap-path-prefix=" + str(out) + "=/build/fremont"
    for tree, name in [(src, "cecd"), (audio, "cec-audio-control")]:
        options = ["--frozen", "--release", "-p", name]
        run(tree, "cargo", "build", *options)
        if name == "cecd":
            run(tree, "cargo", "test", "--release", "--frozen", "-p", "linux-cec", "--lib")
        run(tree, "cargo", "test", *options, "--", "--test-threads=3")
        print(name, digest(out / "target/release" / name), flush=True)


if __name__ == "__main__":
    main()
