#!/usr/bin/env python3

import gzip
import hashlib
import io
import json
import shutil
import subprocess
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT / "Src"
PACKAGE_ROOT = ROOT / "packages"
PACKAGE_DIR = PACKAGE_ROOT / "raw"

# Main repo
API_ROOT = "https://git.astronand.dev/Hyperion/HyperionOS/raw/branch/main"
DEV_ROOT = "https://git.astronand.dev/Hyperion/HyperionOS/raw/branch/1.2-dev"

# Local repo
# API_ROOT = "http://localhost:8000"

DEFAULT_VERSION = "0.0.0"
DEFAULT_DESCRIPTION = "No description provided"
DEFAULT_AUTHORS = []
DEFAULT_DEPENDENCIES = []


def debug(message):
    print(f"[COMPILE] {message}", flush=True)


def file_hash(path):
    hasher = hashlib.md5()

    with open(path, "rb") as file:
        while chunk := file.read(1024 * 1024):
            hasher.update(chunk)

    return hasher.hexdigest()


def exclude(info):
    parts = info.name.split("/")

    if ".git" in parts or "__pycache__" in parts:
        return None

    if info.name.endswith(".pyc"):
        return None

    return info


def reproducible_filter(info):
    info = exclude(info)

    if info is None:
        return None

    info.mtime = 0
    info.uid = 0
    info.gid = 0
    info.uname = ""
    info.gname = ""

    return info


def read_file(folder, names, default):
    for name in names:
        file = folder / name

        if file.is_file():
            return file.read_text(encoding="utf-8").strip()

    return default


def read_authors(folder):
    authors_file = folder / "authors.txt"

    if not authors_file.exists():
        return DEFAULT_AUTHORS

    authors = []

    for line in authors_file.read_text(encoding="utf-8").splitlines():
        line = line.strip()

        if line:
            authors.append(line)

    return authors if authors else DEFAULT_AUTHORS


def read_dependencies(folder):
    dependencies_file = folder / "dependencies.txt"

    if not dependencies_file.exists():
        return DEFAULT_DEPENDENCIES

    dependencies = []

    for line in dependencies_file.read_text(encoding="utf-8").splitlines():
        line = line.strip()

        if line:
            dependencies.append(line)

    return dependencies if dependencies else DEFAULT_DEPENDENCIES


def require_compressor(command):
    executable = shutil.which(command)

    if executable is None:
        raise RuntimeError(
            f"Missing compressor: {command}. "
            f"Install {command} and try again."
        )

    return executable


def compress_external(command, arguments, data):
    executable = require_compressor(command)

    process = subprocess.run(
        [executable, *arguments],
        input=data,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )

    if process.returncode != 0:
        error = process.stderr.decode(
            "utf-8",
            errors="replace",
        ).strip()

        raise RuntimeError(
            f"{command} compression failed: "
            f"{error or 'Unknown error'}"
        )

    return process.stdout


def create_tar(folder):
    tar_data = io.BytesIO()

    with tarfile.open(
        fileobj=tar_data,
        mode="w",
        format=tarfile.PAX_FORMAT,
    ) as archive:
        archive.add(
            folder,
            arcname=folder.name,
            filter=reproducible_filter,
        )

    return tar_data.getvalue()


def write_archive(path, data):
    with open(path, "wb") as file:
        file.write(data)

    digest = file_hash(path)

    debug(f"Generated {path.name}: {digest}")

    return digest


def create_package(folder):
    name = folder.name

    debug(f"Packing {name}")

    tar_data = create_tar(folder)

    tar_path = PACKAGE_DIR / f"{name}.tar"
    tar_hash = write_archive(tar_path, tar_data)

    gzip_path = PACKAGE_DIR / f"{name}.tar.gz"
    gzip_data = gzip.compress(
        tar_data,
        compresslevel=9,
        mtime=0,
    )
    gzip_hash = write_archive(gzip_path, gzip_data)

    zstd_path = PACKAGE_DIR / f"{name}.tar.zst"
    zstd_data = compress_external(
        "zstd",
        ["-q", "-19", "-T1", "-c"],
        tar_data,
    )
    zstd_hash = write_archive(zstd_path, zstd_data)

    lz4_path = PACKAGE_DIR / f"{name}.tar.lz4"
    lz4_data = compress_external(
        "lz4",
        ["-q", "-12", "-c"],
        tar_data,
    )
    lz4_hash = write_archive(lz4_path, lz4_data)

    metadata = {
        "id": name,
        "description": read_file(
            folder,
            ["description.md", "description.txt"],
            DEFAULT_DESCRIPTION,
        ),
        "authors": read_authors(folder),
        "dependencies": read_dependencies(folder),
        "version": read_file(
            folder,
            ["version.txt"],
            DEFAULT_VERSION,
        ),

        "tarball": f"{API_ROOT}/packages/raw/{name}.tar",
        "tarball_hash": tar_hash,

        "gz": f"{API_ROOT}/packages/raw/{name}.tar.gz",
        "gz_hash": gzip_hash,

        "zstd": f"{API_ROOT}/packages/raw/{name}.tar.zst",
        "zstd_hash": zstd_hash,

        "lz4": f"{API_ROOT}/packages/raw/{name}.tar.lz4",
        "lz4_hash": lz4_hash,
    }

    pkg_file = PACKAGE_ROOT / f"{name}.pkg"

    with open(pkg_file, "w", encoding="utf-8") as file:
        json.dump(metadata, file, indent=4)
        file.write("\n")

    debug(f"Generated {pkg_file.name}")

    return tar_path, gzip_path, zstd_path, lz4_path

def load_spm():
    spm_file = ROOT / "spm.json"

    if not spm_file.exists():
        return {
            "refs": {},
            "maintainers": [],
            "packages": {},
        }

    with open(spm_file, "r", encoding="utf-8") as file:
        data = json.load(file)

    data.setdefault("refs", {})
    data.setdefault("maintainers", [])
    data.setdefault("packages", {})

    return data


def update_spm():
    spm = load_spm()

    packages = {}

    for pkg in sorted(PACKAGE_ROOT.glob("*.pkg")):
        with open(pkg, "r", encoding="utf-8") as file:
            metadata = json.load(file)

        package_id = metadata["id"]

        packages[package_id] = (
            f"{API_ROOT}/packages/{pkg.name}"
        )

    spm["packages"] = packages
    spm["self"] = f"{API_ROOT}/spm.json"

    with open(ROOT / "spm.json", "w", encoding="utf-8") as file:
        json.dump(spm, file, indent=4)
        file.write("\n")

    debug("Generated spm.json")


def main():
    if not SOURCE.is_dir():
        debug("Src directory missing")
        return 1

    try:
        require_compressor("zstd")
        require_compressor("lz4")

        if PACKAGE_ROOT.exists():
            shutil.rmtree(PACKAGE_ROOT)

        PACKAGE_DIR.mkdir(parents=True, exist_ok=True)
        count = 0

        for folder in sorted(SOURCE.iterdir()):
            if folder.is_dir():
                create_package(folder)
                count += 1

        update_spm()
        debug(f"Compiled {count} packages")
        debug(f"Generated {count * 3} tarballs")
        debug("Complete")

        return 0

    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        debug(f"Error: {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
