# AI Hardware Engineering Docker Image
# Tools: SystemVerilog, VHDL, SystemC, formal verification and waveforms
# Base: Ubuntu 26.04 LTS

FROM ubuntu:26.04@sha256:da6fc2be547864451aa253836dd926da33623312df4a9a243e35dc877c378a78 AS base

ENV DEBIAN_FRONTEND=noninteractive
ENV TZ=UTC

ARG UBUNTU_SNAPSHOT=20261001T000000Z
# The pinned minimal base has no CA bundle yet. Bootstrap ca-certificates with
# APT TLS peer checks disabled; signed metadata and package hashes remain verified.
RUN rm -f /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources && \
    printf '%s\n' \
      "deb [check-valid-until=no] https://snapshot.ubuntu.com/ubuntu/${UBUNTU_SNAPSHOT} resolute main restricted universe multiverse" \
      "deb [check-valid-until=no] https://snapshot.ubuntu.com/ubuntu/${UBUNTU_SNAPSHOT} resolute-updates main restricted universe multiverse" \
      "deb [check-valid-until=no] https://snapshot.ubuntu.com/ubuntu/${UBUNTU_SNAPSHOT} resolute-security main restricted universe multiverse" \
      "deb [check-valid-until=no] https://snapshot.ubuntu.com/ubuntu/${UBUNTU_SNAPSHOT} resolute-backports main restricted universe multiverse" \
      > /etc/apt/sources.list && \
    apt-get -o Acquire::https::Verify-Peer=false update && \
    apt-get -o Acquire::https::Verify-Peer=false install -y --no-install-recommends \
    autoconf \
    bison \
    build-essential \
    ca-certificates \
    ccache \
    clang \
    cmake \
    curl \
    flex \
    g++ \
    gawk \
    git \
    gperf \
    graphviz \
    help2man \
    libboost-all-dev \
    libffi-dev \
    libfl-dev \
    libfl2 \
    libgoogle-perftools-dev \
    liblz4-dev \
    libreadline-dev \
    libspeechd-dev \
    libssl-dev \
    libwayland-dev \
    libx11-xcb-dev \
    libxcb-render0-dev \
    libxcb-shape0-dev \
    libxcb-xfixes0-dev \
    libxkbcommon-dev \
    make \
    ninja-build \
    numactl \
    perl \
    pkg-config \
    python3 \
    python3-pip \
    python3-venv \
    tcl-dev \
    wget \
    xdot \
    unzip \
    zlib1g \
    zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

ARG BUILD_JOBS=4
ENV CARGO_BUILD_JOBS=${BUILD_JOBS}

ARG RUST_VERSION=1.100.1
ARG RUSTUP_VERSION=1.29.4
ARG RUSTUP_TARGET=x86_64-unknown-linux-gnu
ARG RUSTUP_INIT_SHA256=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13
RUN curl --proto '=https' --tlsv1.2 -sSf \
        "https://static.rust-lang.org/rustup/archive/${RUSTUP_VERSION}/${RUSTUP_TARGET}/rustup-init" \
        -o /tmp/rustup-init && \
    echo "${RUSTUP_INIT_SHA256}  /tmp/rustup-init" | sha256sum -c - && \
    chmod +x /tmp/rustup-init && \
    /tmp/rustup-init -y --profile minimal --default-toolchain "${RUST_VERSION}" && \
    rm /tmp/rustup-init
ENV PATH="/root/.cargo/bin:${PATH}"

# ============================================================
# Build Verilator
# ============================================================
FROM base AS verilator-build
ARG VERILATOR_REV=bbb60a403932a9f695cb6ff001ceb73de6ad9234
RUN git clone --filter=blob:none https://github.com/verilator/verilator.git /opt/verilator-src && \
    git -C /opt/verilator-src checkout --detach "${VERILATOR_REV}" && \
    cd /opt/verilator-src && \
    autoconf && \
    ./configure --prefix=/opt/verilator && \
    make -j"${BUILD_JOBS}" && \
    make install

# ============================================================
# Build Yosys
# ============================================================
FROM base AS yosys-build
# Yosys uses CMake and C++20. Use the release submodules for bundled libraries.
ARG YOSYS_REV=fef57373cb4dd79fa27f5f4d1e8e0fcbf8502026
ARG CMAKE_PIP_VERSION=4.5.1
RUN python3 -m venv /opt/cmake && /opt/cmake/bin/pip install --no-cache-dir "cmake==${CMAKE_PIP_VERSION}"
ENV PATH="/opt/cmake/bin:${PATH}"
RUN git clone --filter=blob:none https://github.com/YosysHQ/yosys.git /opt/yosys-src && \
    git -C /opt/yosys-src checkout --detach "${YOSYS_REV}" && \
    git -C /opt/yosys-src submodule update --init --recursive && \
    cmake -S /opt/yosys-src -B /opt/yosys-src/build \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++ \
      -DCMAKE_INSTALL_PREFIX=/opt/yosys \
      -DYOSYS_USE_BUNDLED_LIBS=ON && \
    cmake --build /opt/yosys-src/build -j"${BUILD_JOBS}" && \
    cmake --install /opt/yosys-src/build

# ============================================================
# Install SymbiYosys
# ============================================================
FROM base AS sby-build
COPY --from=yosys-build /opt/yosys /opt/yosys
ENV PATH="/opt/yosys/bin:${PATH}"
ARG SBY_REV=b21f778333efc1e7c33fe22b56d43f87e4f759d4
RUN git clone --filter=blob:none https://github.com/YosysHQ/sby.git /opt/sby-src && \
    git -C /opt/sby-src checkout --detach "${SBY_REV}" && \
    make -C /opt/sby-src install PREFIX=/opt/sby

# ============================================================
# Build Yices 2 SMT solver
# ============================================================
# Not packaged in Ubuntu resolute. yices is EQY's preferred SMT solver and the
# checker SBY uses to validate abc-engine counterexamples (aigsmt).
FROM base AS yices-build
RUN apt-get update && apt-get install -y --no-install-recommends \
    libgmp-dev \
    && rm -rf /var/lib/apt/lists/*
ARG YICES_REV=1fbee54ad4620893f40836a50d74f91d4bf58bb4
RUN git clone https://github.com/SRI-CSL/yices2.git /opt/yices-src && \
    git -C /opt/yices-src checkout --detach "${YICES_REV}" && \
    cd /opt/yices-src && \
    autoconf && \
    ./configure --prefix=/opt/yices && \
    make -j"${BUILD_JOBS}" && \
    make install

# ============================================================
# Build EQY (equivalence checking with Yosys)
# ============================================================
# EQY plugins are built against the installed Yosys release. SBY and EQY
# have no standalone releases; use pinned upstream revisions.
FROM yosys-build AS eqy-build
ENV PATH="/opt/yosys/bin:${PATH}"
ARG EQY_REV=d35005d5a794d800484782baf840f8ccee88a649
RUN git clone --filter=blob:none https://github.com/YosysHQ/eqy.git /opt/eqy-src && \
    git -C /opt/eqy-src checkout --detach "${EQY_REV}" && \
    make -C /opt/eqy-src install PREFIX=/opt/eqy

# ============================================================
# Build xezim
# ============================================================
FROM base AS xezim-build
# xezim's cc-rs build requires llvm-ar, which the clang package does not ship.
RUN apt-get update && apt-get install -y --no-install-recommends \
    llvm \
    && rm -rf /var/lib/apt/lists/*
ARG XEZIM_REV=535e2ee81fd1dc5cd2fd7abe6e623cc8d768b46e
RUN git clone --filter=blob:none https://github.com/aionhw/xezim.git /opt/xezim-src && \
    git -C /opt/xezim-src checkout --detach "${XEZIM_REV}" && \
    cd /opt/xezim-src && \
    cargo build --release --features jit --bin xezim && \
    mkdir -p /opt/xezim/bin && \
    cp target/release/xezim /opt/xezim/bin/ && \
    cp -r include /opt/xezim/include

# ============================================================
# Build Surfer waveform viewer
# ============================================================
FROM base AS surfer-build
ARG SURFER_REV=bd749b1f786c1c62cd67893ca71346cbe6983915
ARG TRUNK_VERSION=0.22.2
RUN git clone --filter=blob:none https://gitlab.com/surfer-project/surfer.git /opt/surfer-src && \
    git -C /opt/surfer-src checkout --detach "${SURFER_REV}" && \
    git -C /opt/surfer-src submodule update --init --recursive && \
    cd /opt/surfer-src && \
    rustup target add wasm32-unknown-unknown && \
    curl -fsSL "https://github.com/trunk-rs/trunk/releases/download/v${TRUNK_VERSION}/trunk-x86_64-unknown-linux-gnu.tar.gz" \
        -o /tmp/trunk.tar.gz && \
    tar -xzf /tmp/trunk.tar.gz -C /usr/local/bin trunk && \
    rm /tmp/trunk.tar.gz && \
    cargo build --release --locked --features accesskit --bin surfer --bin surver && \
    RUSTFLAGS="--cfg=web_sys_unstable_apis" trunk build \
        --config=surfer/Trunk.toml index.html --release --public-url /dist --features accesskit && \
    mkdir -p /opt/surfer/bin /opt/surfer/webapp && \
    cp target/release/surfer target/release/surver /opt/surfer/bin/ && \
    cp -a surfer/dist/. /opt/surfer/webapp/ && \
    sed -i 's|/dist/|./|g' /opt/surfer/webapp/index.html

# ============================================================
# Download pinned Verible pre-built binaries
# ============================================================
FROM base AS verible-download
ARG VERIBLE_VERSION=v0.0-4318-g18044dc8
ARG VERIBLE_SHA256=b8a949679a10ee2f469c2966e251ff9e39c738938897691e92cbdedc89f7e88d
RUN mkdir -p /opt/verible && \
    curl -fsSL "https://github.com/chipsalliance/verible/releases/download/${VERIBLE_VERSION}/verible-${VERIBLE_VERSION}-linux-static-x86_64.tar.gz" \
        -o /tmp/verible.tar.gz && \
    echo "${VERIBLE_SHA256}  /tmp/verible.tar.gz" | sha256sum -c - && \
    tar -xzf /tmp/verible.tar.gz --strip-components=1 -C /opt/verible && \
    rm /tmp/verible.tar.gz

# ============================================================
# NVC (VHDL compiler and simulator), release r1.23.1
# ============================================================
FROM base AS nvc-build
ARG NVC_REV=fab54a9e96964b431050d837e163c22282a1df6c
RUN apt-get update && apt-get install -y --no-install-recommends \
    check \
    libdw-dev \
    libtool \
    libzstd-dev \
    llvm-21-dev \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --filter=blob:none https://github.com/nickg/nvc.git /opt/nvc-src && \
    git -C /opt/nvc-src checkout --detach "${NVC_REV}" && \
    cd /opt/nvc-src && \
    ./autogen.sh && \
    mkdir build && cd build && \
    ../configure --prefix=/opt/nvc --with-llvm=/usr/lib/llvm-21/bin/llvm-config && \
    make -j"${BUILD_JOBS}" && \
    make install

# ============================================================
# Accellera SystemC reference implementation, release 3.0.3
# ============================================================
FROM base AS systemc-build
ARG SYSTEMC_REV=d06ac62dd3cb19c38b3f39622af1a7dc2bbc354c
RUN git clone --filter=blob:none https://github.com/accellera-official/systemc.git /opt/systemc-src && \
    git -C /opt/systemc-src checkout --detach "${SYSTEMC_REV}" && \
    cmake -S /opt/systemc-src -B /opt/systemc-src/build \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CXX_STANDARD=17 \
      -DCMAKE_INSTALL_PREFIX=/opt/systemc \
      -DCMAKE_INSTALL_LIBDIR=lib \
      -DBUILD_SHARED_LIBS=OFF \
      -DENABLE_EXAMPLES=ON \
      -DENABLE_REGRESSION=ON && \
    cmake --build /opt/systemc-src/build -j"${BUILD_JOBS}" && \
    cmake --install /opt/systemc-src/build

# ============================================================
# GHDL upstream Ubuntu 26.04 binary (mcode backend)
# ============================================================
FROM base AS ghdl-download
ARG GHDL_VERSION=6.1.0
ARG GHDL_SHA256=86bd86d79574aea8ead17359d8ac89a1c4e56ba344ea9bc9e6e397ae444ffa61
RUN curl -fsSL "https://github.com/ghdl/ghdl/releases/download/v${GHDL_VERSION}/ghdl-mcode-${GHDL_VERSION}-ubuntu26.04-x86_64.tar.gz" -o /tmp/ghdl.tar.gz && \
    echo "${GHDL_SHA256}  /tmp/ghdl.tar.gz" | sha256sum -c - && \
    mkdir /opt/ghdl && tar -xzf /tmp/ghdl.tar.gz --strip-components=1 -C /opt/ghdl && \
    rm /tmp/ghdl.tar.gz

# ============================================================
# Icarus Verilog v13.0
# ============================================================
FROM base AS iverilog-build
ARG ICARUS_REV=dfeee909ed9f20b4870dd93423156c0170c0e1ff
# Build the release source snapshot so the shipped release_tag.h supplies the
# version banner. Keep the existing VPI header and helper paths under /usr.
RUN git clone --filter=blob:none https://github.com/steveicarus/iverilog.git /opt/iverilog-git && \
    mkdir /opt/iverilog-src && \
    git -C /opt/iverilog-git archive "${ICARUS_REV}" | tar -x -C /opt/iverilog-src && \
    cd /opt/iverilog-src && \
    ./configure --prefix=/usr && \
    make -j"${BUILD_JOBS}" && \
    make install DESTDIR=/opt/iverilog-install

# ============================================================
# Accellera IEEE 1800.2-2020 reference implementation
# ============================================================
FROM base AS uvm-download
ARG UVM_2020_VERSION=2020.3.2
ARG UVM_2020_SHA256=4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb
RUN curl -fsSL "https://www.accellera.org/images/downloads/standards/uvm/1800.2-${UVM_2020_VERSION}%20Release.gz" -o /tmp/uvm.tar.gz && \
    echo "${UVM_2020_SHA256}  /tmp/uvm.tar.gz" | sha256sum -c - && \
    mkdir /opt/uvm-2020 && tar -xzf /tmp/uvm.tar.gz --strip-components=1 -C /opt/uvm-2020 && \
    rm /tmp/uvm.tar.gz

# ============================================================
# Final image
# ============================================================
# Official Z3 release (the pinned glibc binaries run on Ubuntu 26.04).
FROM base AS z3-download
ARG Z3_VERSION=5.5.0
ARG Z3_GLIBC_VERSION=2.43
ARG Z3_SHA256=fad139a681b8cbf5bb3a26e910238235b4a7a6e4dff592e76dc15321f128740e
RUN curl -fsSL "https://github.com/Z3Prover/z3/releases/download/z3-${Z3_VERSION}/z3-${Z3_VERSION}-x64-glibc-${Z3_GLIBC_VERSION}.zip" -o /tmp/z3.zip && \
    echo "${Z3_SHA256}  /tmp/z3.zip" | sha256sum -c - && \
    unzip -q /tmp/z3.zip -d /tmp/z3 && \
    mv /tmp/z3/z3-* /opt/z3 && rm /tmp/z3.zip
FROM base AS final

# Runtime dependencies, Python support for SBY/EQY, and the Java oracle JDK.
RUN apt-get update && apt-get install -y --no-install-recommends \
    python3-click \
    default-jdk-headless \
    libdw1 \
    libllvm21 \
    libzstd1 \
    libgnat-14 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=verilator-build /opt/verilator /opt/verilator
COPY --from=yosys-build /opt/yosys /opt/yosys
COPY --from=sby-build /opt/sby /opt/sby
COPY --from=yices-build /opt/yices /opt/yices
COPY --from=eqy-build /opt/eqy /opt/eqy
COPY --from=xezim-build /opt/xezim /opt/xezim
COPY --from=surfer-build /opt/surfer /opt/surfer
COPY --from=z3-download /opt/z3 /opt/z3
COPY --from=verible-download /opt/verible /opt/verible
COPY --from=nvc-build /opt/nvc /opt/nvc
COPY --from=systemc-build /opt/systemc /opt/systemc
COPY --from=ghdl-download /opt/ghdl /opt/ghdl
COPY --from=iverilog-build /opt/iverilog-install/usr/ /usr/
COPY --from=iverilog-build /opt/iverilog-src/COPYING /usr/share/doc/iverilog/COPYING
COPY libs/uvm/1.1d /opt/uvm/1.1d
COPY libs/uvm/1.2 /opt/uvm/1.2
COPY libs/uvm/1800.2-2017 /opt/uvm/1800.2-2017
COPY --from=uvm-download /opt/uvm-2020 /opt/uvm/1800.2-2020

ENV PATH="/opt/verilator/bin:/opt/yosys/bin:/opt/sby/bin:/opt/yices/bin:/opt/eqy/bin:/opt/xezim/bin:/opt/surfer/bin:/opt/verible/bin:/opt/z3/bin:/opt/nvc/bin:/opt/ghdl/bin:${PATH}"
ENV SYSTEMC_HOME=/opt/systemc
ENV XEZIM_UVM_DIR=/opt/uvm
ENV UVM_HOME_12=/opt/uvm/1.2
ENV UVM_HOME_2017=/opt/uvm/1800.2-2017
ENV UVM_HOME_2020=/opt/uvm/1800.2-2020

COPY scripts/serve_surfer_web.sh /opt/surfer/serve_web.sh
COPY scripts/serve_surfer_web.py /opt/surfer/serve_web.py
RUN chmod 0755 /opt/surfer/serve_web.sh

WORKDIR /workspace

# Fail the build if any required command is missing or cannot start.
RUN set -eux; \
    test -x /opt/verilator/bin/verilator; \
    verilator --version; \
    test -x /opt/yosys/bin/yosys; \
    yosys --version; \
    test -x /opt/sby/bin/sby; \
    sby --help >/dev/null; \
    z3 --version; \
    yices-smt2 --version; \
    java -version; \
    javac -version; \
    test -x /opt/eqy/bin/eqy; \
    eqy --help >/dev/null; \
    test -x /opt/xezim/bin/xezim; \
    xezim --help >/dev/null; \
    test -x /opt/surfer/bin/surfer; \
    surfer --version; \
    test -x /opt/surfer/bin/surver; \
    surver --help >/dev/null; \
    test -s /opt/surfer/webapp/index.html; \
    test -x /opt/surfer/serve_web.sh; \
    python3 -m py_compile /opt/surfer/serve_web.py; \
    test -x /opt/verible/bin/verible-verilog-lint; \
    verible-verilog-lint --version; \
    test -f /opt/uvm/1.2/src/uvm_pkg.sv; \
    test -f /opt/uvm/1800.2-2017/src/uvm_pkg.sv; \
    test -f /opt/uvm/1800.2-2020/src/uvm_pkg.sv; \
    nvc --version; \
    ghdl --version; \
    iverilog -V; \
    test -f "${SYSTEMC_HOME}/include/systemc"; \
    test -f "${SYSTEMC_HOME}/lib/libsystemc.a"; \
    if grep -Eq '^(CFLAGS|CXXFLAGS)=.* 0-3 ' /usr/bin/iverilog-vpi; then \
        echo "iverilog-vpi flags still contain 0-3" >&2; exit 1; \
    fi; \
    echo "All EDA tools installed successfully"

CMD ["/bin/bash"]
