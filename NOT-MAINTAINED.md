# This Repository Is Not Maintained

This is important enough to say clearly and in its own file.

## What this repo is

A point-in-time solution to a specific problem: `pip install grpcio` fails on Windows ARM64 because PyPI does not publish a `win_arm64` wheel, and building from source fails without a specific configuration.

This repo contains:

- A working wheel (`grpcio-1.80.0-cp312-cp312-win_arm64.whl`), attached to the tagged release
- The exact configuration required to reproduce it (README.md)
- A PowerShell script that runs the reproduction end-to-end (`build-grpcio-win-arm64.ps1`)

## What this repo is not

- A fork of grpcio.
- An ongoing project.
- A promise of future wheels.
- A support venue.

## What "not maintained" means concretely

**I will not build wheels for other grpcio versions on request.** The build script is documented and reproducible; if you need `grpcio==1.81.0` for `win_arm64`, you can build it yourself using the same steps. I might build newer versions for my own use and publish them here if it's low-effort, but I make no commitment.

**I will not build wheels for other Python versions on request.** Same reasoning. If you need `cp311` or `cp313`, the script supports it; run it yourself.

**I will not respond to bugs about the wheel itself.** If the wheel fails on your machine, it is almost certainly a configuration difference (MSVC version, SDK version, Python patch version) rather than a bug I can fix. Issues about the build script itself, however, are welcome.

**I will not act as an intermediary between users and grpc maintainers.** If you need Windows ARM64 support to be officially supported, comment on [grpc/grpc#39362](https://github.com/grpc/grpc/issues/39362). Your voice there matters more than mine.

**I will not add features to the build script that expand its scope.** It builds one thing: a grpcio wheel for Windows ARM64. If you want it to also build grpcio-tools, grpcio-reflection, or other packages, fork it.

## The proper home for this work

[grpc/grpc#39362](https://github.com/grpc/grpc/issues/39362) is the upstream issue tracking Windows ARM64 support in grpcio. The proper long-term fix is for grpc to add `windows-11-arm` to their CI matrix and publish official wheels to PyPI. When that happens, this repo becomes obsolete in the best possible way.

If you are a grpc maintainer or contributor and this work would be useful upstream, the build configuration and documentation are provided under the PolyForm Noncommercial License 1.0.0. For direct upstream adoption under a permissive license, contact the author.

## What you can expect from me

- The tagged release will remain available. I will not delete this repository or unpublish the release.
- The README will remain accurate for grpcio 1.80.0 on Python 3.12 with the reference toolchain.
- I will not silently change these files after the release is out.

## What you should do

If the wheel works for you, install it and move on with your project. That is the entire point.

If the wheel does not work for you, read the README's troubleshooting section, then use the script to build your own. That is the second-most point.

If you find a real bug in the build script (something that would break the build for anyone, not just your specific machine), open an issue with a full log. I will read it. I might fix it. Do not expect a fast response.

If you want ongoing support, that support lives at [grpc/grpc](https://github.com/grpc/grpc), not here.

---

*Last updated: with the initial release.*
