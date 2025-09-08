# Windows Build Guide

This guide mirrors the GitHub Actions workflow for the Windows Flutter build so your local build matches CI output. A legacy Sciter path is included at the end.

## Match CI Versions

- Rust: 1.75.0 MSVC (`rustup toolchain install 1.75.0 && rustup default 1.75.0-x86_64-pc-windows-msvc`)
- LLVM/Clang: 15.0.6 (optional locally; CI uses it)
- Flutter: 3.24.5 (Windows desktop enabled)
- vcpkg baseline: `6f29f12e82a8293156836ad81cc9bf5af41fe836`

## Prerequisites

- Windows 10/11 (x64)
- Visual Studio 2022 (or Build Tools) with "Desktop development with C++" and a recent Windows SDK
- Git and Python 3
- Rust MSVC toolchain (see versions above)
- Flutter SDK (enable Windows desktop): `flutter config --enable-windows-desktop` then `flutter doctor -v`

Tip: Ensure MSVC, CMake, and Ninja from the VS workload are on PATH. Restart terminals after changing environment variables.

## Clone the repo

```
git clone --recurse-submodules https://github.com/rustdesk/rustdesk
cd rustdesk
```

## Set up vcpkg (pinned to CI baseline)

```
git clone https://github.com/microsoft/vcpkg $env:USERPROFILE\vcpkg
cd $env:USERPROFILE\vcpkg
git checkout 6f29f12e82a8293156836ad81cc9bf5af41fe836
./bootstrap-vcpkg.bat
cd -
$env:VCPKG_ROOT = "$env:USERPROFILE\vcpkg"
[Environment]::SetEnvironmentVariable("VCPKG_ROOT", $env:VCPKG_ROOT, "User")
[Environment]::SetEnvironmentVariable("VCPKG_DEFAULT_TRIPLET", "x64-windows-static", "User")
```

Install dependencies via the repo manifest:

```
& $env:VCPKG_ROOT\vcpkg.exe install --triplet x64-windows-static
```

## Prepare Flutter like CI

1) Pre-cache Windows artifacts

```
flutter doctor -v
flutter precache --windows
```

2) Replace engine with RustDesk custom engine (matches CI)

```
$zip = "windows-x64-release.zip"
Invoke-WebRequest -Uri https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip -OutFile $zip
Expand-Archive -Path $zip -DestinationPath windows-x64-release -Force
$flutterRoot = Split-Path -Parent (Split-Path -Parent (Get-Command flutter).Path)
$engineDir = Join-Path $flutterRoot "bin\cache\artifacts\engine\windows-x64-release"
Copy-Item windows-x64-release\* $engineDir -Recurse -Force
```

3) Optional: Patch Flutter 3.24.5 like CI

```
Copy-Item .github\patches\flutter_3.24.4_dropdown_menu_enableFilter.diff $flutterRoot
Push-Location $flutterRoot
git apply flutter_3.24.4_dropdown_menu_enableFilter.diff
Pop-Location
```

## Generate bridge code (required locally)

CI provides a pre-generated bridge file, but local builds must generate it once:

```
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid
pushd flutter
flutter pub get
popd
flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart
```

## Build Windows (Flutter)

Same flags as CI. Produces an unpacked app; you can also package a portable installer.

Unpacked build (fast local run):

```
python -m pip install -U pip
python .\build.py --flutter --hwcodec --vram --skip-portable-pack
```

Run:

```
flutter\build\windows\x64\runner\Release\rustdesk.exe
```

Portable installer (self-extracting):

```
python -m pip install -U pip
python -m pip install -r .\libs\portable\requirements.txt
python .\build.py --flutter --hwcodec --vram --portable
```

Outputs:
- Unpacked: `flutter\build\windows\x64\runner\Release\rustdesk.exe`
- Installer: `rustdesk-<version>-install.exe` at repo root

Optional extras (like CI artifacts):
- USBMMIDD driver package: download `usbmmidd_v2.zip` from `rustdesk-org/rdev` releases and unpack into your distribution folder if you plan to redistribute.
- Printer driver + adapter: download from `rustdesk/hbb_common` releases; verify checksums and place under `rustdesk\drivers` and root respectively if you need printing features in your bundle.

## Customize via Overlay (no source changes)

You can override Flutter files without editing the main source tree. Place overrides under `overlay/flutter/` mirroring the `flutter/` layout, then use the provided script to build:

```
# Example overlay paths (create these under the repo root):
#   overlay/flutter/assets/logo.png
#   overlay/flutter/lib/app_brand.dart

PowerShell -ExecutionPolicy Bypass -File scripts/build_windows_overlay.ps1 -Portable:$false
```

Flags:
- `-Portable:$true` builds the installer (`--portable`).
- `-SkipPortablePack` passes `--skip-portable-pack` to `build.py`.
- `-KeepOverlay` keeps the overlay files in the working tree after the build (by default they are restored/removed).

Notes:
- The script backs up any existing files it overrides to `.overlay_backup/` and restores them after the build by default.
- It also generates `flutter/lib/generated_bridge.dart` if missing.

## Build: Sciter (legacy)

If you prefer the legacy Sciter UI:

1) Install libraries (static):

```
& $env:VCPKG_ROOT\vcpkg.exe install `
  libvpx:x64-windows-static `
  libyuv:x64-windows-static `
  opus:x64-windows-static `
  aom:x64-windows-static
```

2) Download `sciter.dll` (x64) to output folder(s):
- Debug: `target\debug\sciter.dll`
- Release: `target\release\sciter.dll`
  from: https://raw.githubusercontent.com/c-smile/sciter-sdk/master/bin.win/x64/sciter.dll

3) Build

```
cargo run              # debug
cargo build --release  # release -> target\release\RustDesk.exe
```

## Troubleshooting

- Use the MSVC toolchain (`rustup show`) — GNU toolchain is not supported here.
- If linking errors mention CRT or missing `.lib`, set `VCPKG_DEFAULT_TRIPLET=x64-windows-static` and reinstall.
- Ensure Visual Studio C++ workload + Windows SDK are installed and on PATH.
- Fix any `flutter doctor -v` issues before building.
- Engine mismatch: if the stock engine causes runtime issues, re-apply the custom engine step and run `flutter clean` + rebuild.

## Notes

- CI pins specific versions (see Match CI Versions) for reproducibility. If you deviate, check `.github/workflows/flutter-build.yml`.
- `build.py` builds `libs/virtual_display/dylib`, the Rust library, the Flutter runner, and optionally packs a portable installer via `libs/portable`.
