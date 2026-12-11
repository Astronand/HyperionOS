
#!/usr/bin/env python3
"""
Usage:
    python build.py <target> [--arch cct|oc|ac|nc]
    [--release|--dev]
    [--ext PATH]
    [--workers N]
    [-o PATH]

Targets:
    build
    build-mini
    build-micro
    build-test
    build-mini-test
    build-micro-test
    clean
    prod
    prod-mini
"""

import sys
import os
import shutil
import argparse
import subprocess

from pathlib import Path
from typing import Union
from concurrent.futures import ThreadPoolExecutor, as_completed


PROJECT_ROOT = Path(__file__).resolve().parent
SRC_ROOT = PROJECT_ROOT / "Src"
TEST_ROOT = PROJECT_ROOT / "Test"
BUILD_ROOT = PROJECT_ROOT / "Build"
PROD_ROOT = PROJECT_ROOT / "prod"

DEFAULT_WORKERS = os.cpu_count() or 4

ARCH_BOOT_DIR = {
    "cct": Path("boot") / "cct",
    "oc": Path("boot") / "oc",
    "ac": Path("boot") / "ac",
    "nc": Path("boot") / "nc"
}


def clean():
    if BUILD_ROOT.exists():
        print(f"Removing {BUILD_ROOT} ...")
        shutil.rmtree(BUILD_ROOT)
    else:
        print("Nothing to clean.")


def cleanprod():
    if PROD_ROOT.exists():
        print(f"Removing {PROD_ROOT} ...")
        shutil.rmtree(PROD_ROOT)
    else:
        print("Nothing to clean.")


def get_minify_options(path: Path) -> tuple[bool, bool]:
    try:
        with path.open("r", encoding="utf-8", errors="ignore") as f:
            for _ in range(3):
                line = f.readline()

                if "--:Minify:--" in line:
                    return True, "--:Minify:--!lz4" not in line

    except OSError:
        pass

    return False, False


def has_minify_header(path: Path) -> bool:
    should_minify, _ = get_minify_options(path)
    return should_minify


def minify_file(src: Path) -> str:
    result = subprocess.run(
        ["npm", "exec", "luamin", "--", "-f", str(src)],
        capture_output=True,
        text=True
    )

    if result.returncode != 0:
        raise RuntimeError(
            f"luamin failed for {src}:\n{result.stderr.strip()}"
        )

    return result.stdout


def compress_lz4(data: bytes) -> bytes:
    import lz4.frame
    return lz4.frame.compress(data)


def process_file(
    src: Path,
    dst: Path,
    minify: bool,
    micro: bool
):
    try:
        dst.parent.mkdir(parents=True, exist_ok=True)

        should_minify, should_lz4_compress = get_minify_options(src)

        if should_minify and minify:
            content = minify_file(src)

            if micro and should_lz4_compress:
                compressed = compress_lz4(content.encode("utf-8"))
                dst.write_bytes(compressed)

                return src, "Minified + LZ4"

            dst.write_text(content, encoding="utf-8")

            if micro:
                return src, "Minified (LZ4 disabled)"

            return src, "Minified"

        shutil.copy2(src, dst)

        return src, "Copied"

    except Exception as exc:
        return src, f"ERROR: {exc}"


def process_root(
    src_root: Path,
    out_root: Path,
    minify: bool,
    micro: bool,
    arch: Union[str, None],
    prod: bool,
    workers: int,
    include_test: bool = False
):
    if not src_root.is_dir():
        print(f"Skipping missing build root: {src_root}")
        return

    print(f"Building from {src_root}")
    print(f"Output to     {out_root}")
    print(f"Workers       {workers}")
    print()

    tasks = []

    for pkg_dir in sorted(src_root.iterdir()):
        if not pkg_dir.is_dir():
            continue

        if pkg_dir.name.startswith("Hyperion-firmware-"):
            if pkg_dir.name != f"Hyperion-firmware-{arch}":
                if not prod:
                    continue

        data_dirs = [pkg_dir / "data"]

        if include_test:
            data_dirs.append(pkg_dir / "test")

        for data_dir in data_dirs:
            if not data_dir.is_dir():
                continue

            print(f"== Package: {pkg_dir.name} ({data_dir.name}) ==")

            for src in sorted(data_dir.rglob("*")):
                if not src.is_file():
                    continue

                rel = src.relative_to(data_dir)

                if prod:
                    dst = out_root / pkg_dir.name / rel
                else:
                    dst = out_root / rel

                tasks.append((src, dst))

    if not tasks:
        print("No files to process.\n")
        return

    errors = []

    with ThreadPoolExecutor(max_workers=workers) as executor:
        futures = {
            executor.submit(
                process_file,
                src,
                dst,
                minify,
                micro
            ): src
            for src, dst in tasks
        }

        for future in as_completed(futures):
            src, status = future.result()

            if status.startswith("ERROR:"):
                errors.append((src, status))
                print(f"  ! {src}: {status}")
            else:
                print(f"  {status}: {src.relative_to(src_root)}")

    print()
    
    if errors:
        raise RuntimeError(
            f"{len(errors)} file(s) failed while processing {src_root}"
        )


def install_bootloader(arch: str, release: bool):
    boot_dir = BUILD_ROOT / "root" / ARCH_BOOT_DIR[arch]
    eeprom = boot_dir / "eeprom"

    eeprom_dst_name = "startup.lua" if release else "eeprom"

    if arch == "ac":
        eeprom_dst_name = "uefi.lua"

    if arch != "nc":
        print(f"  Installing: eeprom -> Build/{eeprom_dst_name}")

        shutil.copy2(
            eeprom,
            BUILD_ROOT / eeprom_dst_name
        )
    else:
        print("  Installing: eeprom -> Build/eeprom (reference only)")

        shutil.copy2(
            eeprom,
            BUILD_ROOT / "eeprom"
        )

    if arch in ("cct", "nc"):
        fstab = BUILD_ROOT / "root" / "boot" / "fstab"

        with fstab.open("r") as file:
            content = file.read()

        prefix = "U root;/\n" if arch == "cct" else "U 0:root;/\n"

        with fstab.open("w") as file:
            file.write(prefix + content)


def run_build(
    minify: bool,
    micro: bool,
    include_test: bool,
    arch: Union[str, None],
    release: bool,
    prod: bool,
    ext_roots: list[Path],
    workers: int
):
    clean()
    BUILD_ROOT.mkdir(parents=True, exist_ok=True)

    if prod:
        cleanprod()
        PROD_ROOT.mkdir(parents=True, exist_ok=True)

    out_root = BUILD_ROOT / "root" if arch else BUILD_ROOT

    process_root(
        SRC_ROOT,
        out_root,
        minify,
        micro,
        arch,
        False,
        workers,
        include_test=include_test
    )

    if prod:
        process_root(
            SRC_ROOT,
            PROD_ROOT,
            minify,
            micro,
            arch,
            True,
            workers
        )

    for ext_root in ext_roots:
        process_root(
            ext_root,
            out_root,
            minify,
            micro,
            arch,
            False,
            workers,
            include_test=include_test
        )

        if prod:
            process_root(
                ext_root,
                PROD_ROOT,
                minify,
                micro,
                arch,
                True,
                workers
            )

    if arch:
        print("Installing bootloader files ...")
        install_bootloader(arch, release)
        print()

        boot_root = out_root / "boot"
        disk_root = BUILD_ROOT / "$"

        boot_root.rename(disk_root)


def _make_firstboot_kmod(users):
    lines = [
        "local kernel = ...",
        "local auth = kernel.auth",
        ""
    ]

    for username, password in users:
        u = username.replace("\\", "\\\\").replace("'", "\\'")
        p = password.replace("\\", "\\\\").replace("'", "\\'")

        if username == "root":
            lines.extend([
                "do",
                f"  local ok, err = auth.setPassword(0, '{p}')",
                "  if ok then",
                "    kernel.log('FIRSTBOOT: root password set')",
                "  else",
                "    kernel.log('FIRSTBOOT: root password error: ' .. tostring(err), 'ERROR')",
                "  end",
                "end",
                ""
            ])
        else:
            lines.extend([
                "do",
                f"  local uid, err = auth.newUser('{u}', '{p}')",
                "  if uid then",
                f"    kernel.log('FIRSTBOOT: created user {u} uid=' .. tostring(uid))",
                "  else",
                f"    kernel.log('FIRSTBOOT: failed to create user {u}: ' .. tostring(err), 'ERROR')",
                "  end",
                "end",
                ""
            ])

    lines.extend([
        "do",
        "  local ok, err = pcall(function()",
        "    kernel.vfs.remove('/lib/modules/Hyperion/50_firstboot_users.kmod')",
        "  end)",
        "  if not ok then",
        "    kernel.log('FIRSTBOOT: could not self-delete: ' .. tostring(err), 'WARN')",
        "  end",
        "end"
    ])

    return "\n".join(lines) + "\n"


def inject_makeusers(users, arch):
    base = BUILD_ROOT / "$" if arch else BUILD_ROOT

    kmod_path = (
        base
        / "lib"
        / "modules"
        / "Hyperion"
        / "50_firstboot_users.kmod"
    )

    kmod_path.parent.mkdir(parents=True, exist_ok=True)

    kmod_path.write_text(
        _make_firstboot_kmod(users),
        encoding="utf-8"
    )

    print(
        "  Wrote first-boot user setup -> "
        + str(kmod_path.relative_to(BUILD_ROOT))
    )


def move_build(output_dir: Path):
    output_dir = output_dir.expanduser().resolve()
    build_dir = BUILD_ROOT.resolve()

    if output_dir == build_dir:
        print(f"Build remains at {BUILD_ROOT}")
        return

    if build_dir in output_dir.parents:
        raise ValueError(
            f"Output directory cannot be inside Build: {output_dir}"
        )

    if output_dir in build_dir.parents:
        raise ValueError(
            f"Output directory cannot contain Build: {output_dir}"
        )

    print("Moving build:")
    print(f"  From: {build_dir}")
    print(f"  To:   {output_dir}")

    output_dir.parent.mkdir(parents=True, exist_ok=True)

    if output_dir.exists():
        if output_dir.is_dir():
            shutil.rmtree(output_dir)
        else:
            output_dir.unlink()

    shutil.move(str(build_dir), str(output_dir))

    print(f"Build moved to {output_dir}")


def main():
    parser = argparse.ArgumentParser(
        description="HyperionOS build script"
    )

    parser.add_argument(
        "target",
        choices=[
            "build",
            "build-mini",
            "build-micro",
            "build-test",
            "build-mini-test",
            "build-micro-test",
            "clean",
            "prod",
            "prod-mini"
        ]
    )

    parser.add_argument(
        "--arch",
        choices=["cct", "oc", "ac", "nc"],
        default=None
    )

    parser.add_argument(
        "--release",
        dest="release",
        action="store_true",
        default=True
    )

    parser.add_argument(
        "--dev",
        dest="release",
        action="store_false"
    )

    parser.add_argument(
        "--ext",
        metavar="PATH",
        type=Path,
        action="append",
        default=[]
    )

    parser.add_argument(
        "--workers",
        type=int,
        default=DEFAULT_WORKERS,
        metavar="N",
        help=f"Number of parallel workers (default: {DEFAULT_WORKERS})"
    )

    parser.add_argument(
        "--makeuser",
        metavar=("USERNAME", "PASSWORD"),
        nargs=2,
        action="append",
        default=[]
    )

    parser.add_argument(
        "-o",
        "--out",
        metavar="PATH",
        type=Path,
        default=None
    )

    args = parser.parse_args()

    if args.workers < 1:
        parser.error("--workers must be at least 1")

    if args.makeuser and args.release:
        parser.error("--makeuser is only allowed with --dev builds")

    if args.target == "clean":
        clean()
        return

    ext_roots = []

    for path in args.ext:
        path = path.expanduser().resolve()

        if not path.is_dir():
            parser.error(f"External build root does not exist: {path}")

        ext_roots.append(path)

    if args.out is not None:
        output_dir = args.out.expanduser().resolve()

        if output_dir == BUILD_ROOT.resolve():
            args.out = None
        elif BUILD_ROOT.resolve() in output_dir.parents:
            parser.error("Output directory cannot be inside Build")
        elif output_dir in BUILD_ROOT.resolve().parents:
            parser.error("Output directory cannot contain Build")

    prod = "prod" in args.target
    minify = "mini" in args.target or "micro" in args.target
    micro = "micro" in args.target
    include_test = "test" in args.target

    run_build(
        minify=minify,
        micro=micro,
        include_test=include_test,
        arch=args.arch,
        release=args.release,
        prod=prod,
        ext_roots=ext_roots,
        workers=args.workers
    )

    if args.makeuser:
        print("Injecting first-boot user setup ...")

        inject_makeusers(
            args.makeuser,
            args.arch
        )

        print()

    if args.out is not None:
        move_build(args.out)
    else:
        print(f"Build output: {BUILD_ROOT}")

    print("Build complete.")


if __name__ == "__main__":
    main()
