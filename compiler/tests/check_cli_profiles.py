"""Exercise self-hosted CLI profiles, output placement and program arguments."""

import argparse
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile


def check(driver: Path, work: Path, other_output: Path) -> None:
    """Build for both targets, run the host artifact and verify VM argument forwarding."""
    target = "windows-x64" if os.name == "nt" else "linux-x64"
    other = "linux-x64" if target == "windows-x64" else "windows-x64"
    extension = ".exe" if target == "windows-x64" else ".elf"
    other_extension = ".elf" if extension == ".exe" else ".exe"

    def invoke(*args, code=0) -> str:
        proc = subprocess.run([driver, *args], cwd=work, capture_output=True, encoding="utf-8", timeout=45)
        assert proc.returncode == code, (args, proc.returncode, proc.stdout, proc.stderr)
        return proc.stdout

    source = work / "ví dụ.tg"
    source.write_text("print(42)\n", encoding="utf-8")
    artifacts = work / "kết quả"
    artifacts.mkdir()
    report = invoke("build", source, "--profile", "release", "--target-dir", artifacts, "--verbose")
    assert f"{target} release ssa" in report, report
    image = artifacts / f"ví dụ.{target}{extension}"
    assert image.is_file(), image
    if os.name != "nt":
        assert stat.S_IMODE(image.stat().st_mode) == 0o700
    launched = subprocess.run([image], cwd=work, capture_output=True, text=True, timeout=20)
    assert (launched.returncode, launched.stdout.strip()) == (0, "42"), launched

    copy = work / f"alias{extension}"
    if os.name != "nt":
        copy.write_bytes(b"previous output")
        copy.chmod(0o600)
    output = invoke("build", source, "--release", "-o", copy, "--backend-stats", "--quiet")
    if os.name != "nt":
        assert stat.S_IMODE(copy.stat().st_mode) == 0o700
    assert output == "", output
    assert hashlib.sha256(copy.read_bytes()).digest() == hashlib.sha256(image.read_bytes()).digest()
    assert "debug ssa" in invoke("build", source, "--profile=dev", "--debug", "--verbose", "-o", copy)

    invoke("build", source, "--target", other, "--target-dir", artifacts)
    other_image = artifacts / f"ví dụ.{other}{other_extension}"
    magic = b"MZ" if other_extension == ".exe" else b"\x7fELF"
    assert other_image.read_bytes().startswith(magic)
    other_output.write_bytes(other_image.read_bytes())

    listed = invoke("target", "list").splitlines()
    assert "android-arm64 aarch64 arm64-v8a aapcs64 64 ELF64" in listed
    assert "android-armv7 armv7 armeabi-v7a aapcs32-softfp 32 ELF32" in listed
    assert "android-x86_64 x86_64 x86_64 sysv-amd64 64 ELF64" in listed
    assert "macos-x64 x86_64 darwin-x86_64 sysv-amd64 64 Mach-O64" in listed
    assert "macos-arm64 aarch64 darwin-arm64 darwin-aapcs64 64 Mach-O64" in listed
    assert "uefi-x64 x86_64 efi microsoft-x64 64 PE32+" in listed
    firmware = work / "firmware.tg"
    firmware.write_text("def efi_main(image: int, system_table: int) -> int:\n    return image & 1\n", encoding="utf-8")
    report = invoke("build", firmware, "--release", "--target=uefi-x64", "--target-dir", artifacts, "--backend-stats")
    assert "no module-level code" in report, report
    efi = artifacts / "firmware.uefi-x64.efi"
    assert efi.read_bytes()[:2] == b"MZ"
    invoke("build", firmware, "--release", "--target=x86_64-unknown-uefi", "--target-dir", artifacts)
    firmware.write_text("def efi_main() -> int:\n    return 0\n", encoding="utf-8")
    assert "expected def efi_main" in invoke("build", firmware, "--target=uefi-x64", "--target-dir", artifacts, code=1)
    firmware.write_text("def efi_main(image: int, system_table: int) -> int:\n    return 0\n\nprint(42)\n", encoding="utf-8")
    assert "does not support executable statements at module scope" in invoke(
        "build", firmware, "--target=uefi-x64", "--target-dir", artifacts, code=1,
    )
    for name, cpu in (("macos-x64", 0x01000007), ("macos-arm64", 0x0100000C)):
        invoke("build", source, "--target", name, "--target-dir", artifacts)
        mach = artifacts / f"ví dụ.{name}.macho"
        assert mach.read_bytes()[:8] == b"\xcf\xfa\xed\xfe" + cpu.to_bytes(4, "little")
        if os.name != "nt":
            assert stat.S_IMODE(mach.stat().st_mode) == 0o700
    for name, elf_class, machine, option in (
        ("android-arm64", 2, 183, ("--target", "android-arm64")),
        ("android-armv7", 1, 40, ("--target=android-armv7",)),
        ("android-x86_64", 2, 62, ("--target=android-x86_64",)),
    ):
        invoke("build", source, *option, "--target-dir", artifacts)
        android = artifacts / f"ví dụ.{name}.elf"
        blob = android.read_bytes()
        assert blob[:6] == b"\x7fELF" + bytes([elf_class, 1])
        assert int.from_bytes(blob[18:20], "little") == machine
        if os.name != "nt":
            assert stat.S_IMODE(android.stat().st_mode) == 0o700
        assert f"{name} does not support --backend-stats" in invoke(
            "build", source, *option, "--backend-stats", "--target-dir", artifacts, code=2,
        )
        assert android.read_bytes() == blob
    assert "unsupported target android" in invoke(
        "build", source, "--target=android", "--target-dir", artifacts, code=2,
    )

    invalid_args = (
        ("--profile", "custom", "-o", copy),
        ("--profile=release", "--debug", "-o", copy),
        ("--target-dir", work / "absent"),
        ("--target-dir", artifacts, "-o", copy),
        ("--verbose", "--quiet", "-o", copy),
        ("-o", source),
    )
    for args in invalid_args:
        invoke("build", source, *args, code=2)
    assert source.read_text(encoding="utf-8") == "print(42)\n"

    argv = work / "argv.tg"
    argv.write_text("import sys\nfor i in range(1, len(sys.argv)):\n    print(sys.argv[i])\n", encoding="utf-8")
    passed = ["--profile", "two words", "--", "--verbose"]
    assert invoke("run", argv, "--", *passed).splitlines() == passed
    assert invoke("run", argv, *passed).splitlines() == passed

    serial = "R3CT80WLYZL"
    argument_forms = ([serial], ["-s", serial], ["--serial", "two words"], ["", serial])
    native_argv = work / "native_argv.tg"
    # ELF currently omits argv[0]. Keep this probe independent of that migration.
    first_app_arg = 1 if os.name == "nt" else 0
    native_argv.write_text(
        argv.read_text(encoding="utf-8").replace("range(1,", f"range({first_app_arg},"),
        encoding="utf-8",
    )
    invoke("build", native_argv, "-o", copy)
    for args in argument_forms:
        assert invoke("run", argv, *args).splitlines() == args
        assert invoke("run", argv, "--", *args).splitlines() == args
        launched = subprocess.run([copy, *args], cwd=work, capture_output=True, text=True, timeout=20)
        assert (launched.returncode, launched.stdout.splitlines()) == (0, args), launched
    assert invoke("run", argv, "--", "--", serial).splitlines() == ["--", serial]

    project = work / "dự án có khoảng trắng"
    project.mkdir()
    primary = project / "ứng dụng.tg"
    primary.write_text("print(73)\n", encoding="utf-8")
    secondary = project / "helper.tg"
    secondary.write_text(argv.read_text(encoding="utf-8"), encoding="utf-8")
    example = project / "example.tg"
    example.write_text("import sys\nprint(sys.argv[len(sys.argv) - 1])\n", encoding="utf-8")
    manifest = project / "tigr.toml"
    manifest.write_text(
        '[package]\nname = "demo"\nversion = "0.1.0"\n'
        '[[bin]]\nname = "primary"\npath = "ứng dụng.tg"\n'
        '[[lib]]\nname = "library"\npath = "lib.tg"\n'
        '[[bin]]\nname = "helper"\npath = "helper.tg"\n'
        '[[example]]\nname = "primary"\npath = "example.tg"\n'
        '[[test]]\nname = "primary"\npath = "ứng dụng.tg"\n'
        '[[bench]]\nname = "primary"\npath = "ứng dụng.tg"\n',
        encoding="utf-8",
    )
    relative_manifest = manifest.relative_to(work)
    lock = project / "tigr.lock"
    assert "lockfile is required" in invoke("run", "--manifest-path", manifest, "--locked", code=2)
    assert not lock.exists()
    assert invoke("run", "--manifest-path", relative_manifest).strip() == "73"
    saved = lock.read_bytes()
    assert json.loads(saved) == {"format": 1, "manifests": [{
        "path": "tigr.toml", "name": "demo", "version": "0.1.0",
        "sha256": hashlib.sha256(manifest.read_bytes()).hexdigest(),
    }]}
    assert invoke("run", "--manifest-path", manifest, "--frozen").strip() == "73"
    assert saved == lock.read_bytes()
    original_manifest = manifest.read_bytes()
    manifest.write_bytes(original_manifest + b"\n# lock change\n")
    assert "lockfile is out of date" in invoke("build", "--manifest-path", manifest, "--frozen", "-o", copy, code=2)
    assert saved == lock.read_bytes()
    invoke("build", "--manifest-path", manifest, "--offline", "-o", copy)
    assert saved != lock.read_bytes() and not list(project.glob("tigr.lock.tmp-*"))
    invoke("build", "--manifest-path", manifest, "--locked", "-o", copy)
    assert invoke("run", f"--manifest-path={relative_manifest}", "--bin=helper", "--", *passed).splitlines() == passed
    invoke("build", "--manifest-path", relative_manifest)
    project_image = project / f"primary.{target}{extension}"
    launched = subprocess.run([project_image], cwd=work, capture_output=True, text=True, timeout=20)
    assert (launched.returncode, launched.stdout.strip()) == (0, "73"), launched
    discovered = subprocess.run([driver, "run"], cwd=project, capture_output=True, text=True, timeout=20)
    assert (discovered.returncode, discovered.stdout.strip()) == (0, "73"), discovered
    nested = project / "tầng một" / "tầng hai"
    nested.mkdir(parents=True)
    (nested / "tigr.toml").mkdir()
    discovered = subprocess.run([driver, "run", "--locked"], cwd=nested, capture_output=True, text=True, timeout=20)
    assert (discovered.returncode, discovered.stdout.strip()) == (0, "73"), discovered
    built = subprocess.run([driver, "build", "--quiet"], cwd=nested, capture_output=True, text=True, timeout=20)
    assert built.returncode == 0 and (project / f"primary.{target}{extension}").is_file(), built
    nearer = nested.parent / "tigr.toml"
    nearer.write_text('[package]\nname = "near"\n[[bin]]\nname = "near"\npath = "near.tg"\n', encoding="utf-8")
    (nested.parent / "near.tg").write_text("print(74)\n", encoding="utf-8")
    discovered = subprocess.run([driver, "run"], cwd=nested, capture_output=True, text=True, timeout=20)
    assert (discovered.returncode, discovered.stdout.strip()) == (0, "74"), discovered
    chosen = subprocess.run([driver, "run", "--manifest-path", manifest], cwd=nested, capture_output=True, text=True, timeout=20)
    assert (chosen.returncode, chosen.stdout.strip()) == (0, "73"), chosen
    invoke("build", "--manifest-path", manifest, "--bin", "helper", "-o", copy)
    invoke("build", "--manifest-path", manifest, "--bin", "absent", "-o", copy, code=2)
    invoke("build", "--manifest-path", manifest, source, "-o", copy, code=2)
    invoke("run", "--manifest-path=", code=2)
    invoke("run", "--manifest-path", work / "missing.toml", code=2)
    assert invoke("run", "--manifest-path", relative_manifest, "--package=demo", "--example", "primary", "--", *passed).strip() == passed[-1]
    for kind in ("example", "test", "bench"):
        invoke("build", "--manifest-path", manifest, "--package", "demo", f"--{kind}=primary", "--target-dir", artifacts)
        product_image = artifacts / f"primary.{target}.{kind}{extension}"
        launched = subprocess.run([product_image, "example input"], cwd=work, capture_output=True, text=True, timeout=20)
        expected = "example input" if kind == "example" else "73"
        assert (launched.returncode, launched.stdout.strip()) == (0, expected), launched
    assert "unknown package" in invoke("run", "--manifest-path", manifest, "--package", "missing", code=2)
    assert "unknown example" in invoke("build", "--manifest-path", manifest, "--example", "missing", code=2)
    assert "conflicting product selectors" in invoke(
        "build", "--manifest-path", manifest, "--bin", "primary", "--test", "primary", code=2,
    )
    assert "build selector" in invoke("run", "--manifest-path", manifest, "--bench", "primary", code=2)

    workspace_manifest = project / "workspace.toml"
    workspace_manifest.write_text(
        '[workspace]\nmembers = [\n    "first",\n    "broken",\n    "last member",\n]\n', encoding="utf-8",
    )
    for directory, name, body in (
        ("first", "first", "print(81)\n"),
        ("broken", "broken", "missing_symbol()\n"),
        ("last member", "last", "print(83)\n"),
    ):
        member = project / directory
        member.mkdir()
        (member / "main.tg").write_text(body, encoding="utf-8")
        (member / "tigr.toml").write_text(
            f'[package]\nname = "{name}"\nversion = "0.1.0"\n[[bin]]\nname = "same"\npath = "main.tg"\n',
            encoding="utf-8",
        )
    workspace_args = ("--manifest-path", workspace_manifest, "--workspace", "--target-dir", artifacts)
    first = artifacts / f"first--same.{target}{extension}"
    last = artifacts / f"last--same.{target}{extension}"
    invoke("build", *workspace_args, code=1)
    assert first.is_file() and not last.exists()
    events = [json.loads(line) for line in invoke(
        "build", *workspace_args, "--keep-going", "--message-format=json", code=1,
    ).splitlines()]
    assert [event["reason"] for event in events] == [
        "compiler-artifact", "compiler-message", "compiler-artifact", "build-finished",
    ], events
    assert not events[-1]["success"] and last.is_file()
    for product, expected in ((first, "81"), (last, "83")):
        result = subprocess.run([product], cwd=work, capture_output=True, text=True, timeout=20)
        assert (result.returncode, result.stdout.strip()) == (0, expected), result
    invoke("build", *workspace_args, "--exclude=broken")
    parallel = [json.loads(line) for line in invoke(
        "build", *workspace_args, "--exclude=broken", "--jobs=2", "--message-format=json",
    ).splitlines()]
    assert [event["reason"] for event in parallel] == [
        "build-worker-started", "build-worker-started", "compiler-artifact", "build-worker-finished",
        "compiler-artifact", "build-worker-finished", "build-finished",
    ], parallel
    assert all(event["exit_code"] == 0 for event in parallel if event["reason"] == "build-worker-finished")
    assert not list(artifacts.glob("*.worker-*"))
    cached_workspace = (*workspace_args, "--exclude=broken", "--jobs=2", "--incremental", "--message-format=json")
    invoke("build", *cached_workspace)
    parallel_hits = [json.loads(line) for line in invoke("build", *cached_workspace).splitlines()]
    assert sum(event["reason"] == "build-cache-hit" for event in parallel_hits) == 2, parallel_hits
    serial = [json.loads(line) for line in invoke(
        "build", *workspace_args, "--exclude=broken", "--config=build.jobs=2", "-j", "1", "--message-format=json",
    ).splitlines()]
    assert [event["reason"] for event in serial] == ["compiler-artifact", "compiler-artifact", "build-finished"], serial
    assert "positive integer" in invoke("build", *workspace_args, "--jobs=0", code=2)
    assert "conflicting --jobs" in invoke("build", *workspace_args, "--jobs=2", "-j", "3", code=2)
    assert invoke("run", "--manifest-path", workspace_manifest, "--package=last").strip() == "83"
    invoke("build", "--manifest-path", workspace_manifest, "--package", "last", "-o", copy)
    invoke("build", *workspace_args, "--exclude=absent", code=2)
    invoke("build", *workspace_args, "--package=first", code=2)
    invoke("build", "--manifest-path", workspace_manifest, "--exclude=broken", code=2)
    invoke("build", "--manifest-path", workspace_manifest, "--workspace", "-o", copy, code=2)
    invoke("run", "--manifest-path", workspace_manifest, code=2)

    workspace_manifest.write_text(
        '[workspace]\nmembers = ["last member", "first", "broken", "core"]\n', encoding="utf-8",
    )
    core = project / "core"
    core.mkdir()
    (core / "src").mkdir()
    (core / "src" / "coreutil.tg").write_text("def answer() -> int:\n    return 89\n", encoding="utf-8")
    (core / "tigr.toml").write_text(
        '[package]\nname = "core"\nversion = "1.0.0"\n[[lib]]\nname = "coreutil"\npath = "src/coreutil.tg"\n',
        encoding="utf-8",
    )
    first_manifest = project / "first" / "tigr.toml"
    first_text = first_manifest.read_text(encoding="utf-8")
    first_manifest.write_text(first_text + '[dependencies]\ncore = "1.0.0"\n', encoding="utf-8")
    last_manifest = project / "last member" / "tigr.toml"
    last_text = last_manifest.read_text(encoding="utf-8")
    last_manifest.write_text(last_text + '[dependencies]\nfirst = "0.1.0"\n', encoding="utf-8")
    (project / "last member" / "main.tg").write_text("from coreutil import answer\nprint(answer())\n", encoding="utf-8")
    events = [json.loads(line) for line in invoke(
        "build", *workspace_args, "--exclude=broken", "--message-format=json",
    ).splitlines()]
    assert [Path(event["path"]) for event in events if event["reason"] == "compiler-artifact"] == [first, last], events
    assert invoke("run", "--manifest-path", workspace_manifest, "--package=last").strip() == "89"
    result = subprocess.run([last], cwd=work, capture_output=True, text=True, timeout=20)
    assert (result.returncode, result.stdout.strip()) == (0, "89"), result
    last.unlink()
    last_manifest.write_text(last_text + '[dependencies]\nfirst = "*"\nbroken = "0.1.0"\n', encoding="utf-8")
    log = invoke("build", *workspace_args, "--keep-going", code=1)
    assert "skipped package last after dependency broken failed" in log and not last.exists(), log
    parallel = [json.loads(line) for line in invoke(
        "build", *workspace_args, "--keep-going", "--jobs", "2", "--message-format=json", code=1,
    ).splitlines()]
    assert {Path(event["path"]) for event in parallel if event["reason"] == "build-worker-started"} == {
        first, artifacts / f"broken--same.{target}{extension}",
    }, parallel
    assert any("skipped package last" in event.get("message", "") for event in parallel), parallel
    assert not last.exists() and not parallel[-1]["success"] and not list(artifacts.glob("*.worker-*"))
    first_manifest.write_text(first_text + '[dependencies]\nlast = "0.1.0"\n', encoding="utf-8")
    assert "last -> first -> last" in invoke("build", *workspace_args, code=2)
    first_manifest.write_text(first_text + '[dependencies]\ncore = "2.0.0"\n', encoding="utf-8")
    assert "dependency core requires 2.0.0, found 1.0.0" in invoke("build", *workspace_args, code=2)
    first_manifest.write_text(first_text + '[dependencies]\nunknown = "1.0.0"\n', encoding="utf-8")
    assert "unknown workspace dependency unknown" in invoke("build", *workspace_args, code=2)

    first_manifest.write_text(first_text, encoding="utf-8")
    feature_manifest = (
        last_text + '[optional-dependencies]\ncore = "1.0.0"\n'
        '[features]\ndefault = ["use-core"]\nuse-core = [\n  "with-core",\n]\n'
        'with-core = ["dep:core", "use-core"]\nempty-feature = []\n'
    )
    last_manifest.write_text(feature_manifest, encoding="utf-8")
    feature_args = ("--manifest-path", workspace_manifest, "--package=last")
    assert invoke("run", *feature_args).strip() == "89"
    assert "module `coreutil` not found" in invoke("run", *feature_args, "--no-default-features", code=1)
    assert invoke("run", *feature_args, "--no-default-features", "--features", "last/use-core,empty-feature").strip() == "89"
    assert invoke("run", *feature_args, "--no-default-features", "--all-features").strip() == "89"
    assert "unknown feature first/use-core" in invoke("run", *feature_args, "--features=first/use-core", code=2)
    assert "unknown feature typo" in invoke("build", *feature_args, "--features", "typo", "-o", copy, code=2)
    no_defaults_output = work / f"without-defaults{extension}"
    assert "module `coreutil` not found" in invoke(
        "build", *feature_args, "--no-default-features", "-o", no_defaults_output, code=1,
    )
    assert not no_defaults_output.exists()
    invoke("build", *feature_args, "--no-default-features", "-F", "core", "--features=empty-feature", "-o", copy)
    result = subprocess.run([copy], cwd=work, capture_output=True, text=True, timeout=20)
    assert (result.returncode, result.stdout.strip()) == (0, "89"), result
    last_manifest.write_text(feature_manifest + 'invalid = ["dep:absent"]\n', encoding="utf-8")
    assert "names unknown optional dependency absent" in invoke("run", *feature_args, code=2)
    workspace_manifest.write_text('[workspace]\nmembers = ["../outside"]\n', encoding="utf-8")
    assert "relative child directory" in invoke("build", *workspace_args, code=2)

    manifest.write_bytes(original_manifest + b'[dependencies]\ncached = "1.0.0"\n')
    primary.write_text("from cached_api import answer\nprint(answer())\n", encoding="utf-8")
    assert "not installed for offline resolution" in invoke("run", "--manifest-path", manifest, "--offline", code=2)
    installed = project / "modules" / "cached"
    installed.mkdir(parents=True)
    cached_manifest = installed / "tigr.toml"
    cached_manifest.write_text('[package]\nname = "cached"\nversion = "1.0.0"\n', encoding="utf-8")
    (installed / "cached_api.tg").write_text("def answer() -> int:\n    return 91\n", encoding="utf-8")
    assert invoke("run", "--manifest-path", manifest, "--offline").strip() == "91"
    assert invoke("run", "--manifest-path", manifest, "--frozen").strip() == "91"
    assert json.loads(lock.read_bytes())["manifests"][-1]["path"] == "modules/cached/tigr.toml"
    cached_manifest.write_text('[package]\nname = "cached"\nversion = "2.0.0"\n', encoding="utf-8")
    assert "dependency cached requires 1.0.0, found 2.0.0" in invoke("run", "--manifest-path", manifest, "--offline", code=2)

    config_dir = work / "cấu hình"
    config_dir.mkdir()
    configured_artifacts = config_dir / "sản phẩm #1"
    configured_artifacts.mkdir()
    config_modules = config_dir / "mô đun"
    config_modules.mkdir()
    (config_modules / "configured_api.tg").write_text("def answer() -> int:\n    return 97\n", encoding="utf-8")
    config_file = config_dir / "build settings.toml"
    config_file.write_text(
        f'[build]\ntarget = "{other}"\nprofile = "custom"\ntarget-dir = "sản phẩm #1"  # relative to config\n'
        '[run]\npath = "mô đun"\n[term]\nmessage-format = "json"\nverbose = true\n'
        '[profile.custom]\ninherits = "release"\noptimize = false\n',
        encoding="utf-8",
    )
    algorithm = work / "algorithm.tg"
    algorithm.write_text(
        "def work(count: int) -> int:\n    total: int = 0\n    for i in range(count):\n"
        "        total += i * 8 + 0\n    return total\nprint(work(32))\n",
        encoding="utf-8",
    )
    settings = ("--config", config_file.relative_to(work))
    events = [json.loads(line) for line in invoke("build", algorithm, *settings).splitlines()]
    assert (events[0]["profile"], events[0]["target"]) == ("custom", other), events
    configured_image = configured_artifacts / f"algorithm.{other}{other_extension}"
    assert configured_image.is_file()
    comparison = work / f"comparison{other_extension}"
    invoke("build", algorithm, "--debug", "--target", other, "-o", comparison)
    assert configured_image.read_bytes() == comparison.read_bytes()
    invoke("build", algorithm, "--release", "--target", other, "-o", comparison)
    assert configured_image.read_bytes() != comparison.read_bytes()
    events = [json.loads(line) for line in invoke(
        "build", algorithm, *settings, '--config=build.profile="release"', "--target", target, "--quiet", "-o", copy,
    ).splitlines()]
    assert [event["reason"] for event in events] == ["compiler-artifact", "build-finished"], events
    assert (events[0]["profile"], events[0]["target"]) == ("release", target), events
    assert invoke("build", algorithm, *settings, '--config=build.profile="release"', "--debug",
                  "--target", target, "--quiet", "--message-format=short", "-o", copy) == ""
    cli = work / "configured-run.tg"
    cli.write_text("from configured_api import answer\nprint(answer())\n", encoding="utf-8")
    assert invoke("run", *settings, cli).strip() == "97"
    assert invoke("run", argv, "--config", "app-value").splitlines() == ["--config", "app-value"]
    assert "unknown config key" in invoke("build", algorithm, "--config=build.unknown=true", "-o", copy, code=2)
    assert "cannot read config" in invoke("run", "--config", work / "missing.toml", argv, code=2)
    assert "profile inheritance cycle" in invoke(
        "build", algorithm, *settings, '--config=profile.custom.inherits="custom"', "-o", copy, code=2,
    )

    library_project = work / "thư viện"
    library_project.mkdir()
    library_manifest = library_project / "tigr.toml"
    library_package = '[package]\nname = "math"\nversion = "0.1.0"\n'
    library_target = '[[lib]]\nname = "math"\npath = "math.tg"\n'
    library_manifest.write_text(library_package + library_target, encoding="utf-8")
    library_source = library_project / "math.tg"
    library_source.write_text(
        'bias: int = 5\n\ndef hidden(value: int) -> int:\n    return value + bias\n\n'
        '@callback("C")\ndef sum_six(a: int, b: int, c: int, d: int, e: int, f: int) -> int:\n'
        '    return hidden(a + b + c + d + e + f)\n\n'
        '@callback("C")\ndef sum_eight(a: int, b: int, c: int, d: int, e: int, f: int, g: int, h: int) -> int:\n'
        '    return hidden(a + b + c + d + e + f + g + h)\n\n'
        '@callback("C")\ndef adjust(value: i8) -> i8:\n    return i8(int(value) + 2)\n\n'
        '@callback("C")\ndef version() -> int:\n    return 7\n',
        encoding="utf-8",
    )
    library_extension = ".dll" if os.name == "nt" else ".so"
    invoke("build", "--manifest-path", library_manifest, "--lib=math")
    invoke("build", "--manifest-path", library_manifest, "--lib=math", "--target=android-arm64")
    android_library = library_project / "math.android-arm64.so"
    android_blob = android_library.read_bytes()
    assert android_blob[:4] == b"\x7fELF" and int.from_bytes(android_blob[16:18], "little") == 3
    library_image = library_project / f"math.{target}{library_extension}"
    if os.name != "nt":
        assert library_image.stat().st_mode & 0o111 == 0
    image = library_image.read_bytes()
    if os.name == "nt":
        pe = int.from_bytes(image[60:64], "little")
        assert image[pe:pe + 4] == b"PE\0\0" and image[pe + 23] & 0x20
        assert int.from_bytes(image[pe + 136:pe + 140], "little") > 0
        from _ctypes import FreeLibrary as unload
        library = ctypes.WinDLL(str(library_image))
    else:
        assert image[:4] == b"\x7fELF" and int.from_bytes(image[16:18], "little") == 3
        from _ctypes import dlclose as unload
        library = ctypes.CDLL(str(library_image))
    try:
        library.sum_six.argtypes = (ctypes.c_int64,) * 6
        library.sum_six.restype = ctypes.c_int64
        assert library.sum_six(1, 2, 3, 4, 5, 6) == 26
        library.sum_eight.argtypes = (ctypes.c_int64,) * 8
        library.sum_eight.restype = ctypes.c_int64
        assert library.sum_eight(*range(1, 9)) == 41
        library.adjust.argtypes = (ctypes.c_int8,)
        library.adjust.restype = ctypes.c_int8
        assert library.adjust(-7) == -5
        library.version.argtypes = ()
        assert library.version() == 7
        assert not hasattr(library, "hidden")
    finally:
        unload(library._handle)
    library_contents = library_source.read_text(encoding="utf-8")
    library_source.write_text("def hidden() -> int:\n    return 1\n", encoding="utf-8")
    assert "root functions declared with @callback" in invoke(
        "build", "--manifest-path", library_manifest, "--lib", code=1,
    )
    assert library_image.read_bytes() == image

    (library_project / "program.tg").write_text("print(101)\n", encoding="utf-8")
    executable_targets = "".join(
        f'[[{kind}]]\nname = "math"\npath = "program.tg"\n' for kind in ("bin", "example", "test", "bench")
    )
    library_source.write_text(library_contents, encoding="utf-8")
    library_manifest.write_text(library_package + executable_targets + library_target, encoding="utf-8")
    batch = [json.loads(line) for line in invoke(
        "build", "--manifest-path", library_manifest, "--all-targets", "--message-format=json",
    ).splitlines()]
    assert [event["reason"] for event in batch] == ["compiler-artifact"] * 5 + ["build-finished"], batch
    assert Path(batch[4]["path"]) == library_image and library_image.read_bytes() == image
    for kind, artifact in zip(("bin", "example", "test", "bench"), batch[:4], strict=True):
        product_suffix = "" if kind == "bin" else f".{kind}"
        program = library_project / f"math.{target}{product_suffix}{extension}"
        assert Path(artifact["path"]) == program, artifact
        proc = subprocess.run([program], capture_output=True, text=True, timeout=20)
        assert (proc.returncode, proc.stdout.strip()) == (0, "101"), proc
    assert "conflicting product selectors" in invoke(
        "build", "--manifest-path", library_manifest, "--all-targets", "--bin=math", code=2,
    )
    library_batch = invoke("build", "--manifest-path", library_manifest, "--all-targets", "--jobs=3", "--quiet")
    assert library_batch == "" and library_image.read_bytes() == image
    assert not list(library_project.glob("*.worker-*"))
    if os.name != "nt":
        (library_project / "external.tg").write_text(
            '@extern("C", dll="libc.so.6", name="llabs")\ndef libc_abs(value: int) -> int:\n    pass\n\n'
            'state: list[int] = [2]\n\n@callback("C")\ndef probe(value: int) -> int:\n'
            '    return libc_abs(value) + state[0]\n',
            encoding="utf-8",
        )
        library_manifest.write_text(library_package + library_target.replace("math.tg", "external.tg"), encoding="utf-8")
        external = library_project / "external.so"
        invoke("build", "--manifest-path", library_manifest, "--lib", "--release", "-o", external)
        for _ in range(2):
            imported = ctypes.CDLL(str(external))
            try:
                imported.probe.argtypes = (ctypes.c_int64,)
                imported.probe.restype = ctypes.c_int64
                assert imported.probe(-39) == 41
            finally:
                unload(imported._handle)

    # Every stdout line must be JSON, including when regular progress is requested.
    output = invoke("build", source, "-o", copy, "--message-format=json", "--verbose", "--backend-stats")
    events = [json.loads(line) for line in output.splitlines()]
    assert [event["reason"] for event in events] == [
        "build-started", "backend-stats", "compiler-artifact", "build-finished",
    ], events
    assert events[-2]["path"] == str(copy) and events[-1]["success"], events

    original = copy.read_bytes()
    output = invoke("build", source, "-o", copy, "--message-format=json", "--timings", "--quiet")
    events = [json.loads(line) for line in output.splitlines()]
    assert [event["reason"] for event in events] == [
        "build-timing", "build-timing", "build-timing", "compiler-artifact", "build-finished",
    ], events
    assert [event["phase"] for event in events[:3]] == ["frontend", "codegen", "write"], events
    assert all(type(event["elapsed_ms"]) is int and event["elapsed_ms"] >= 0 for event in events[:3]), events
    assert original == copy.read_bytes(), "timing changed the generated image"
    human = invoke("build", source, "-o", copy, "--timings", "--quiet")
    assert [line.split()[2] for line in human.splitlines()] == ["frontend", "codegen", "write"], human

    bad_source = work / "lỗi.tg"
    bad_source.write_text("missing_symbol()\n", encoding="utf-8")
    output = invoke("build", bad_source, "-o", copy, "--timings", "--message-format=json", code=1)
    events = [json.loads(line) for line in output.splitlines()]
    assert [event["reason"] for event in events] == ["build-timing", "compiler-message", "build-finished"], events
    assert events[0]["phase"] == "frontend" and not events[-1]["success"], events
    for args, code in (
        ((bad_source, "-o", copy), 1),
        ((source, '--bad="value"'), 2),
        ((source, "--color", "always"), 2),
    ):
        output = invoke("build", "--message-format", "json", *args, code=code)
        events = [json.loads(line) for line in output.splitlines()]
        assert events[0]["reason"] == "compiler-message" and events[0]["level"] == "error", events
        assert events[-1] == {"reason": "build-finished", "success": False}, events
    colored = invoke("build", bad_source, "-o", copy, "--color=always", "--message-format=short", code=1)
    assert "\x1b[31m" in colored and "nothing written" not in colored, colored
    for color in ("auto", "never"):
        plain = invoke("build", bad_source, "-o", copy, f"--color={color}", code=1)
        assert "\x1b[" not in plain and "missing_symbol" in plain, plain
    plain_json = invoke("build", bad_source, "-o", copy, "--color=auto", "--message-format=json", code=1)
    assert "\x1b[" not in plain_json and len([json.loads(line) for line in plain_json.splitlines()]) == 2
    if os.name != "nt":
        import pty
        master, slave = pty.openpty()
        try:
            with subprocess.Popen([driver, "build", bad_source, "-o", copy, "--color=auto"], cwd=work, stdout=slave) as proc:
                os.close(slave)
                slave = -1
                chunks = []
                while True:
                    try:
                        chunk = os.read(master, 4096)
                    except OSError as error:
                        if error.errno != errno.EIO:
                            raise
                        break
                    if not chunk:
                        break
                    chunks.append(chunk)
                assert proc.wait(timeout=20) == 1
            assert b"\x1b[31m" in b"".join(chunks), chunks
        finally:
            if slave >= 0:
                os.close(slave)
            os.close(master)
    print(f"PASS {target} CLI profiles, placement, reporting, project products and runtime arguments")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=Path)
    parser.add_argument("scratch", type=Path)
    parser.add_argument("other_output", type=Path)
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=options.scratch) as directory:
        check(options.driver.resolve(), Path(directory).resolve(), options.other_output.resolve())
