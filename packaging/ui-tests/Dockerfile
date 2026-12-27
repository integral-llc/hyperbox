# The QML tests in Linux on an Apple Silicon Mac, off screen (`just test-ui`): the offscreen
# platform has no OpenGL on macOS, and with real windows the tests take the desktop's focus. The
# image of packaging/ci is Arch, which has no arm64 build. Keep the Qt and Rust versions the same
# as there.
FROM ubuntu:24.04
ARG QT_VERSION=6.12.0
ARG RUST_VERSION=1.95.0
ENV DEBIAN_FRONTEND=noninteractive
# As packaging/appimage/Dockerfile: build tools and headers, then the libraries that Qt loads.
# xvfb: the offscreen platform gets its OpenGL through an X display.
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential pkg-config curl ca-certificates git file python3 python3-venv clang lld rsync \
      libicu-dev libwayland-dev libgl1-mesa-dev libegl1-mesa-dev libxkbcommon-dev libfontconfig1-dev \
      libfreetype6-dev libsqlite3-dev libdbus-1-3 dbus dbus-daemon xkb-data libnss3 libnspr4 libxcomposite1 libxdamage1 \
      libxrandr2 libxtst6 libxkbfile1 libdrm2 libgbm1 libxshmfence1 libxkbcommon-x11-0 libvulkan1 \
      libgl1-mesa-dri libegl-mesa0 libpulse0 libgssapi-krb5-2 libasound2t64 libminizip1t64 \
      libsm6 libice6 libxfixes3 liblcms2-2 libsnappy1v5 libwebp7 libwebpdemux2 libwebpmux3 \
      libgstreamer1.0-0 libgstreamer-plugins-base1.0-0 libgstreamer-gl1.0-0 \
      xvfb xauth libgl1 libglx-mesa0 libpipewire-0.3-0t64 \
      fonts-dejavu fonts-liberation fonts-noto-core \
  && rm -rf /var/lib/apt/lists/*
RUN python3 -m venv /opt/aqt && /opt/aqt/bin/pip install --no-cache-dir aqtinstall==3.3.0 \
  && /opt/aqt/bin/aqt install-qt -O /opt/qt linux_arm64 desktop "$QT_VERSION" linux_gcc_arm64 \
       -m qtwebengine qtpdf qtwebchannel qtpositioning qtmultimedia qtshadertools \
  && ln -s /opt/qt/$QT_VERSION/gcc_* /opt/qt/current \
  # As there: Qt's own ICU link names hide the system's.
  && rm -f /opt/qt/current/lib/libicuuc.so /opt/qt/current/lib/libicui18n.so /opt/qt/current/lib/libicudata.so
ENV RUSTUP_HOME=/opt/rustup RUSTUP_TOOLCHAIN=$RUST_VERSION
RUN curl -sSf https://sh.rustup.rs | CARGO_HOME=/opt/cargo sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION"
# No debug info, as in packaging/ci.
ENV QMAKE=/opt/qt/current/bin/qmake LD_LIBRARY_PATH=/opt/qt/current/lib CARGO_HOME=/cache/cargo \
    PATH=/opt/cargo/bin:/opt/qt/current/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    CARGO_TARGET_DIR=/cache/target CARGO_BUILD_RUSTC_WRAPPER= CARGO_INCREMENTAL=0 \
    CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0
# The copied checkout belongs to the Mac's user; `--changed` asks git.
RUN git config --system --add safe.directory /cache/src
WORKDIR /cache
