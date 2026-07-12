# grpcio for Windows ARM64

A point-in-time build of `grpcio==1.80.0` targeting `win_arm64` for Python 3.12.

This repository exists because PyPI does not currently publish a `win_arm64` wheel for grpcio, and building from source requires a specific configuration that is not obvious from the error messages. The wheel here was built on Windows 11 24H2 ARM64 and is provided so that the next developer who needs to install ChromaDB, opentelemetry-exporter-otlp-proto-grpc, bumble, or any other package that depends on grpcio does not have to repeat the investigation.

> **This repository is not maintained.** It is a one-time artifact, submitted to [grpc/grpc#39362](https://github.com/grpc/grpc/issues/39362) for upstream adoption. When grpc adds `windows-11-arm` to their wheel-build CI matrix, PyPI will publish official wheels and this repo should be considered obsolete. Until then, use what's here at your own risk.

---

## Quick install

Download the wheel from the [latest release](../../releases/latest), then:

```powershell
pip install grpcio-1.80.0-cp312-cp312-win_arm64.whl
```

Verify the wheel before installing:

```powershell
Get-FileHash grpcio-1.80.0-cp312-cp312-win_arm64.whl -Algorithm SHA256
# Expected: 1BD2FE31FAE074EF469789E0A74226F4A360512DE64AA2A7CF7000C363F597C8
```

That is the only command most people need. The rest of this document is for anyone who wants to build their own wheel, understand why the stock build fails, or adapt this process for a different grpcio version or Python version.

---

## Why the stock build fails

Running `pip install grpcio --no-binary :all:` on Windows ARM64 produces a series of errors that look unrelated to each other but share a common root cause. The errors are not, as the community has sometimes assumed, evidence that Windows ARM64 is architecturally unsupported. They are symptoms of two specific and fixable problems:

1. **Pip's default build isolation rebuilds Cython from source**, even though Cython publishes a working `win_arm64` wheel on PyPI. When pip creates an isolated build environment for grpcio, it installs Cython into that environment via a pip resolver that does not find the wheel, and attempts to build Cython from source. This build fails at the link stage with `LNK1104: cannot open file`, referring to a linker output file whose path has been truncated.

2. **Grpcio's source tree contains paths deep enough to exceed Windows's legacy 260-character path limit** when combined with pip's default temporary build directory. The deepest affected paths are in `src/core/ext/upb-gen/envoy/extensions/...`, which regularly produce source filenames around 180 characters on their own. When pip nests this tree inside `C:\Users\<user>\AppData\Local\Temp\pip-install-xxxxxxxx\grpcio_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\`, the total exceeds the limit. This manifests as `C1083: Cannot open compiler generated file: ''` during compile, or `LNK1181: cannot open input file` during link, depending on which tool is first to trip over the truncation.

Enabling Windows long-path support helps but does not fully resolve the issue, because not every tool in the MSVC chain uses long-path-aware APIs consistently. The reliable fix is to extract the source to a short path and build from there.

---

## What already works

Before describing the fix, it is worth being explicit about what does not need fixing.

Grpcio's `setup.py` already recognizes `win-arm64` as a build target. It emits the following messages during configure:

```
Found cython-generated files...
SSE2 not enabled on win-arm64 platform
ASM Builds for BoringSSL currently not supported on: win-arm64
```

These are correct behaviors. The first confirms Cython-generated C sources are in the tree and do not need regeneration. The second disables x86 SIMD intrinsics. The third skips BoringSSL's hand-tuned assembly files (which have no ARM64 Windows variant) and falls back to the portable C crypto implementation.

**No C or C++ changes are required for grpcio to compile on Windows ARM64.** The ARM64 MSVC toolchain compiles every source file in the grpcio tree — BoringSSL (pure C path), abseil, re2, c-ares, protobuf, upb, and grpc core C++ — producing only benign `size_t` / `int`-width conversion warnings identical to the ones the x64 build emits. The architectural work is already done; what is missing is the CI infrastructure to build it regularly, and a build configuration that avoids the path-length cliff.

---

## Build it yourself

If you want to reproduce the wheel rather than trust this repository's artifact, the process takes 30 to 90 minutes depending on hardware. The included `build-grpcio-win-arm64.ps1` script encodes all of this and runs it end-to-end with preflight checks.

### Prerequisites

Install the following before starting. Skip items you already have.

- **Python 3.12 ARM64** from [python.org](https://www.python.org/downloads/windows/). Must be the ARM64 installer, not the AMD64/Intel installer running under emulation. Verify with `python -c "import platform; print(platform.machine())"` — expected output is `ARM64`.
- **Visual Studio Build Tools 2022** with the "Desktop development with C++" workload and the **ARM64 build tools** component. The default install does not include ARM64; you must explicitly check it. The working configuration used MSVC 14.44.35207 and Windows SDK 10.0.26100.0.
- **A Python virtual environment** to build into. The wheel embeds the Python version it was built for, but not the specific venv path.

### Using the script

```powershell
.\build-grpcio-win-arm64.ps1 -VenvPath C:\path\to\your\.venv
```

The script performs preflight checks (ARM64 Python, Visual Studio ARM64 tools, `LongPathsEnabled`, PyPI reachability), installs the build prerequisites into your venv, extracts the source to a short path, runs the build, verifies the wheel, and runs a smoke test. If anything is missing or misconfigured, it reports exactly what to fix.

### Doing it by hand

If you prefer to run the steps manually rather than trust the script, they are:

#### Step 1 — Enable Windows long paths

Run this in an **elevated** PowerShell (right-click PowerShell, "Run as Administrator"):

```powershell
New-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" `
  -Name "LongPathsEnabled" -Value 1 -PropertyType DWORD -Force
```

Verify it stuck:

```powershell
reg query "HKLM\SYSTEM\CurrentControlSet\Control\FileSystem" /v LongPathsEnabled
# Expected: LongPathsEnabled    REG_DWORD    0x1
```

Restart your shell (and ideally your machine) after setting this. Some services cache the flag.

#### Step 2 — Set a short TMPDIR for the session

In a normal (non-elevated) PowerShell where you will run the build:

```powershell
$env:TMP = "C:\t"
$env:TEMP = "C:\t"
New-Item -ItemType Directory -Force -Path C:\t | Out-Null
```

This is per-session. If you open a new terminal, set it again.

#### Step 3 — Install prerequisites into your venv

```powershell
& "C:\path\to\your\.venv\Scripts\pip.exe" install cython setuptools wheel
```

The `cython` step installs a pre-built `cp39-abi3-win_arm64` wheel from PyPI. This is the single most important non-obvious prerequisite. Without it, pip's build isolation will try (and fail) to build Cython from source during grpcio's build. Installing it explicitly into the venv, combined with `--no-build-isolation` in step 5, bypasses that trap.

#### Step 4 — Download and extract the grpcio source

```powershell
Remove-Item -Recurse -Force C:\g -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path C:\g | Out-Null
Set-Location C:\g

& "C:\path\to\your\.venv\Scripts\pip.exe" download grpcio==1.80.0 `
    --no-binary :all: --no-deps -d C:\g

tar -xzf C:\g\grpcio-1.80.0.tar.gz -C C:\g
Rename-Item C:\g\grpcio-1.80.0 C:\g\grpcio
```

The extraction to `C:\g\grpcio` (12 characters) instead of pip's default temporary directory is what keeps the deepest source paths under 260 characters. This matters.

#### Step 5 — Build

```powershell
Set-Location C:\g\grpcio
& "C:\path\to\your\.venv\Scripts\python.exe" -m pip wheel . `
    --no-build-isolation --no-deps -w C:\g\wheels -v 2>&1 | `
  Tee-Object -FilePath C:\g\build.log
```

Expect 30 to 90 minutes depending on hardware. The build is single-threaded for most of its duration; additional cores do not significantly help.

Output: `C:\g\wheels\grpcio-1.80.0-cp312-cp312-win_arm64.whl`

#### Step 6 — Verify

```powershell
Get-FileHash C:\g\wheels\grpcio-1.80.0-cp312-cp312-win_arm64.whl -Algorithm SHA256
```

The hash will not match the one in this repository if you rebuild — different build timestamps and paths are embedded in the wheel metadata. This is expected and does not indicate a problem. The wheel is still functionally equivalent.

Smoke-test the install:

```powershell
& "C:\path\to\your\.venv\Scripts\pip.exe" install C:\g\wheels\grpcio-1.80.0-cp312-cp312-win_arm64.whl

& "C:\path\to\your\.venv\Scripts\python.exe" -c @"
import grpc
print('version:', grpc.__version__)
ch = grpc.insecure_channel('localhost:50051')
print('channel created:', ch)
ch.close()
print('OK')
"@
```

If all three lines print and the script exits cleanly, the wheel is functional.

---

## Troubleshooting

### The build fails with `C1083: Cannot open compiler generated file: ''`

The source path is too long. Confirm that you extracted to `C:\g\grpcio` and not somewhere deeper. Confirm `$env:TMP` is set to `C:\t` in the shell where you are running the build, not just the one where you set it. Confirm `LongPathsEnabled` is `0x1` in the registry.

### The build fails with `LNK1181: cannot open input file`

Same root cause as the above, at a later stage. Same fixes apply. If you are certain your paths are short, confirm you are not running in a terminal with a stale environment from before the registry change; close and reopen PowerShell entirely.

### The build fails with `BackendUnavailable: Cannot import 'setuptools.build_meta'`

You ran `--no-build-isolation` without installing setuptools into your venv. Run `pip install setuptools wheel` in the venv first.

### The Cython build fails with `LNK1104: cannot open file Parsing.cp312-win_arm64.exp`

You ran the build without first installing Cython into the venv, so pip's build isolation is trying to build Cython from source. Run `pip install cython` in the venv and retry with `--no-build-isolation`.

### I need Python 3.11 or 3.13, not 3.12

The build process should work. The wheel filename will change to reflect the new Python version (`cp311` or `cp313`). The SHA-256 in this repository only applies to the Python 3.12 build. Do not mix wheels across Python versions.

### Will this work for newer grpcio releases?

Probably. The fundamental issues — path length and build isolation — are not version-specific. Change `grpcio==1.80.0` in step 4 to your desired version. If the build fails, check whether grpcio has changed its build system in a way that invalidates these instructions.

---

## What the wheel contains

This is a standard grpcio wheel. It includes the compiled `grpc._cython.cygrpc` Python extension and all supporting Python modules. It does not include grpcio-tools, grpcio-reflection, or any other grpc ecosystem package; those are separate wheels that must be installed separately. At the time of this writing, `grpcio-tools` and friends have the same Windows ARM64 gap as `grpcio` itself and would need a similar build process to produce.

The wheel is built with:

| Parameter | Value |
|-----------|-------|
| Python | 3.12 ARM64 (from python.org) |
| Compiler | MSVC 14.44.35207 |
| Windows SDK | 10.0.26100.0 |
| Target | win_arm64 |
| grpcio version | 1.80.0 |
| SHA-256 | `1bd2fe31fae074ef469789e0a74226f4a360512de64aa2a7cf7000c363f597c8` |

---

## Upstream

This work exists because of [grpc/grpc#39362](https://github.com/grpc/grpc/issues/39362). The maintainers have acknowledged the request and assigned engineers, but at the time of this writing no PR has been opened and no work has been started.

The scope of what upstream needs to do, based on this investigation, is narrower than the issue thread suggests. The architectural support in `setup.py` already handles Windows ARM64 correctly. What remains is:

1. Add `windows-11-arm` to the wheel-build matrix in `.github/workflows/`.
2. Configure the runner to have `LongPathsEnabled=1` and a short `TMPDIR`.
3. Optionally, teach the build system to emit `\\?\`-prefixed paths when invoking MSVC tools, which would remove the TMPDIR requirement.
4. Document the Windows ARM64 build requirements in the project README.

This is a CI configuration change plus a documentation supplement. No C++ changes. No platform-specific code paths.

---

## License

The build wrapper script, documentation, and this README are released under Apache License 2.0, matching grpc's own licensing.

The wheel artifact is a binary build of grpcio, which is itself Apache 2.0 licensed by the grpc authors. This repository claims no copyright over the wheel contents; it is redistributed under grpc's original license.

---

## Author

Built by Lucas Root on April 20, 2026. Submitted to grpc/grpc for upstream adoption.

Not affiliated with Google, gRPC, or Anthropic. Not supported. Not maintained.
