# Docker toolchain release pins

Release discovery date: 2026-12-20. The root Dockerfile builds named EDA tools
from published releases, with explicit upstream snapshot exceptions where noted.
Commit and archive digests prevent a moving tag from silently changing a build.
Ubuntu packages come from the dated, signed Ubuntu snapshot; they are the
distribution's supported packages, not separately compiled upstream releases.

| Component | Selected release / revision | Official source |
|---|---|---|
| Ubuntu | 26.04.1 LTS, snapshot 20261001T000000Z | [Ubuntu image](https://hub.docker.com/_/ubuntu), [snapshot service](https://snapshot.ubuntu.com/) |
| Rust | 1.100.1 | [official source](https://static.rust-lang.org/dist/channel-rust-stable.toml) |
| rustup | 1.29.4 | [official source](https://static.rust-lang.org/rustup/release-stable.toml) |
| xezim | 0.11.8, `535e2ee81fd1dc5cd2fd7abe6e623cc8d768b46e` | [official source](https://github.com/aionhw/xezim/releases/tag/0.11.8) |
| Verilator | v5.054, `bbb60a403932a9f695cb6ff001ceb73de6ad9234` | [official source](https://github.com/verilator/verilator/tree/v5.054) |
| Yosys | v0.72, `fef57373cb4dd79fa27f5f4d1e8e0fcbf8502026` | [official source](https://github.com/YosysHQ/yosys/releases/tag/v0.72) |
| SBY | snapshot `b21f778333efc1e7c33fe22b56d43f87e4f759d4` (retained; no standalone release) | [official source](https://github.com/YosysHQ/sby) |
| EQY | snapshot `d35005d5a794d800484782baf840f8ccee88a649` (retained; no standalone release) | [official source](https://github.com/YosysHQ/eqy) |
| Yices | yices-2.8.0, `1fbee54ad4620893f40836a50d74f91d4bf58bb4` | [official source](https://github.com/SRI-CSL/yices2/releases/tag/yices-2.8.0) |
| Z3 | 5.5.0 | [official source](https://github.com/Z3Prover/z3/releases/tag/z3-5.5.0) |
| Surfer | v0.7.0, `bd749b1f786c1c62cd67893ca71346cbe6983915` | [official source](https://gitlab.com/surfer-project/surfer/-/releases/v0.7.0) |
| Trunk | 0.22.2 | [official source](https://github.com/trunk-rs/trunk/releases/tag/v0.22.2) |
| Verible | v0.0-4318-g18044dc8 | [official source](https://github.com/chipsalliance/verible/releases/tag/v0.0-4318-g18044dc8) |
| CMake | 4.5.1 | [official source](https://pypi.org/project/cmake/4.5.1/) |
| Java JDK | Ubuntu `default-jdk-headless`, resolved from the pinned signed snapshot; compiler and runtime checked at image build | [Project usage](java/README.md) |
| NVC | `r1.23.1`, `fab54a9e96964b431050d837e163c22282a1df6c` | [release](https://github.com/nickg/nvc/releases/tag/r1.23.1) |
| SystemC | `3.0.3`, `d06ac62dd3cb19c38b3f39622af1a7dc2bbc354c` | [tag](https://github.com/accellera-official/systemc/tree/3.0.3) |
| GHDL | `6.1.0`, upstream Ubuntu 26.04 x86-64 archive (mcode backend) | [release](https://github.com/ghdl/ghdl/releases/tag/v6.1.0) |
| Icarus Verilog | `v13_0`, `dfeee909ed9f20b4870dd93423156c0170c0e1ff` | [release](https://github.com/steveicarus/iverilog/releases/tag/v13_0) |
| UVM 2020 | Accellera `2020.3.2` reference implementation archive | [release](https://www.accellera.org/downloads/standards/uvm) |
| Legacy UVM bundle | `65a3ded36f7f752356de62669fd84e01f4cb0121` (unchanged upstream HEAD) | [repository](https://github.com/nitronis/UVM) |

Run `./scripts/update_docker.sh --dry-run` to preview release updates, or
`./scripts/update_docker.sh` to update the Dockerfile, README version list and
this table and build the local image. Python 3.11+, Git and Docker are required;
`--no-build` skips Docker. Discovery uses the official
[GitHub releases API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release),
[GitLab releases API](https://docs.gitlab.com/api/releases/), Rust and rustup stable
manifests, and PyPI package metadata. Verilator uses published version tags
reachable from its documented stable branch. Source release tags are resolved to commit IDs;
Verible, Z3 and rustup archives are downloaded to calculate and check SHA-256
digests against upstream digests where supplied. Network, asset or document
layout errors stop discovery before any files are changed.

SBY and EQY retain their existing snapshot if no standalone release is available;
their compatibility tags do not trigger snapshot updates. On 2026-12-20,
the pinned snapshots matched both repositories' default-branch heads. Ubuntu, its APT
snapshot, NVC, SystemC, GHDL, Icarus Verilog and the UVM profiles are outside
the automated updater's scope. Release discovery does not establish compatibility; inspect release notes, update tool
documentation and run the image build before accepting upgraded pins.

Run the updater's offline regression checks with
`python3 -m unittest discover -s scripts -p test_update_docker.py -v`.

## Original 2026-10-04 build changes

- Ubuntu 26.04 provides the C++20 compiler required by Yosys. CMake is installed
  in `/opt/cmake` using a virtual environment, respecting system Python isolation.
- Surfer 0.7.0 requires its `f128` and other Git submodules; initialize recursively.
- The Surfer WebAssembly UI follows the v0.7.0 upstream CI build using Trunk 0.21.14.
- Z3 uses the verified official release archive instead of the older Ubuntu package.
- `BUILD_JOBS` defaults to four per compiler stage. Docker can run stages in parallel.
- Rustup, Z3 and Verible downloads are checked against SHA-256 digests in Dockerfile.

Build with `docker build --progress=plain -t ai-hw-engineer:latest .`.
The final image smoke-checks every installed EDA executable. Functional Busicom
results are recorded separately in the system report; a successful image build
alone does not establish RTL correctness.
