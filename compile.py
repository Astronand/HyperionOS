#!/usr/bin/env python3

import concurrent.futures
import gzip
import hashlib
import io
import json
import os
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

# Number of packages to compile simultaneously.
MAX_WORKERS = os.cpu_count()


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


def create_tar(package_folder, package_name, section):
    tar_data = io.BytesIO()

    with tarfile.open(
        fileobj=tar_data,
        mode="w",
        format=tarfile.PAX_FORMAT,
    ) as archive:
        if section == "data":
            folders = ("data", "control")
        else:
            folders = (section,)

        for folder_name in folders:
            folder = package_folder / folder_name

            if not folder.is_dir():
                continue

            archive.add(
                folder,
                arcname=f"{package_name}/{folder_name}",
                recursive=True,
                filter=reproducible_filter,
            )

    return tar_data.getvalue()


def write_archive(path, data):
    with open(path, "wb") as file:
        file.write(data)

    digest = file_hash(path)

    debug(f"Generated {path.name}: {digest}")

    return digest


def create_archive_set(name, section, tar_data):
    if section == "data":
        prefix = name
        metadata_prefix = ""
    else:
        prefix = f"{name}.{section}"
        metadata_prefix = f"{section}_"

    archives = {}

    # Uncompressed TAR
    tar_path = PACKAGE_DIR / f"{prefix}.tar"
    tar_hash = write_archive(tar_path, tar_data)

    archives[f"{metadata_prefix}tarball"] = (
        f"{API_ROOT}/packages/raw/{prefix}.tar"
    )
    archives[f"{metadata_prefix}tarball_hash"] = tar_hash

    # GZIP
    gzip_path = PACKAGE_DIR / f"{prefix}.tar.gz"
    gzip_data = gzip.compress(
        tar_data,
        compresslevel=9,
        mtime=0,
    )
    gzip_hash = write_archive(gzip_path, gzip_data)

    archives[f"{metadata_prefix}gz"] = (
        f"{API_ROOT}/packages/raw/{prefix}.tar.gz"
    )
    archives[f"{metadata_prefix}gz_hash"] = gzip_hash

    # ZSTD
    zstd_path = PACKAGE_DIR / f"{prefix}.tar.zst"
    zstd_data = compress_external(
        "zstd",
        ["-q", "-19", "-T1", "-c"],
        tar_data,
    )
    zstd_hash = write_archive(zstd_path, zstd_data)

    archives[f"{metadata_prefix}zstd"] = (
        f"{API_ROOT}/packages/raw/{prefix}.tar.zst"
    )
    archives[f"{metadata_prefix}zstd_hash"] = zstd_hash

    # LZ4
    lz4_path = PACKAGE_DIR / f"{prefix}.tar.lz4"
    lz4_data = compress_external(
        "lz4",
        ["-q", "-12", "-c"],
        tar_data,
    )
    lz4_hash = write_archive(lz4_path, lz4_data)

    archives[f"{metadata_prefix}lz4"] = (
        f"{API_ROOT}/packages/raw/{prefix}.tar.lz4"
    )
    archives[f"{metadata_prefix}lz4_hash"] = lz4_hash

    return archives


def create_package(folder):
    name = folder.name

    debug(f"Packing {name}")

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
    }

    archive_count = 0

    # Data archive includes both data/ and control/.
    if (folder / "data").is_dir() or (folder / "control").is_dir():
        debug(f"Packing {name}/data and {name}/control")

        data_tar = create_tar(
            folder,
            name,
            "data",
        )

        metadata.update(
            create_archive_set(
                name,
                "data",
                data_tar,
            )
        )

        archive_count += 4

    # Test archive is independent.
    if (folder / "test").is_dir():
        debug(f"Packing {name}/test")

        test_tar = create_tar(
            folder,
            name,
            "test",
        )

        metadata.update(
            create_archive_set(
                name,
                "test",
                test_tar,
            )
        )

        archive_count += 4

    pkg_file = PACKAGE_ROOT / f"{name}.pkg"

    with open(pkg_file, "w", encoding="utf-8") as file:
        json.dump(metadata, file, indent=4)
        file.write("\n")

    debug(f"Generated {pkg_file.name}")

    return archive_count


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


def compile_packages(folders):
    package_count = len(folders)
    archive_count = 0
    completed = 0

    workers = min(MAX_WORKERS, package_count) if package_count else 1

    debug(f"Starting {workers} compilation workers")

    with concurrent.futures.ThreadPoolExecutor(
        max_workers=workers,
        thread_name_prefix="PackageCompiler",
    ) as executor:

        futures = {
            executor.submit(create_package, folder): folder
            for folder in folders
        }

        for future in concurrent.futures.as_completed(futures):
            folder = futures[future]

            try:
                archive_count += future.result()
                completed += 1

                debug(
                    f"Progress: {completed}/{package_count} "
                    f"packages completed"
                )

            except Exception as error:
                debug(f"Failed to compile {folder.name}: {error}")

                for pending in futures:
                    pending.cancel()

                raise

    return package_count, archive_count


def main():
    if not SOURCE.is_dir():
        debug("Src directory missing")
        return 1

    try:
        require_compressor("zstd")
        require_compressor("lz4")

        if MAX_WORKERS < 1:
            raise RuntimeError("MAX_WORKERS must be at least 1")

        if PACKAGE_ROOT.exists():
            shutil.rmtree(PACKAGE_ROOT)

        PACKAGE_DIR.mkdir(parents=True, exist_ok=True)

        folders = sorted(
            folder
            for folder in SOURCE.iterdir()
            if folder.is_dir()
        )

        package_count, archive_count = compile_packages(folders)

        # Only update the repository index after compilation succeeds.
        update_spm()

        debug(f"Compiled {package_count} packages")
        debug(f"Generated {archive_count} tarballs")
        debug("Complete")

        return 0

    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        debug(f"Error: {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())