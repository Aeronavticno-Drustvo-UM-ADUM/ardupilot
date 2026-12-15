# Minimal image for building ArduPilot ChibiOS boards (STM32) with build.sh: ARM toolchain + the Python
# packages waf needs, nothing else. No ArduPilot sources inside: build.sh mounts the checkout at its host
# path and runs itself in here (--docker, or automatically for a hardware board when the host has no
# arm-none-eabi-gcc). Built on demand: docker build -t ardupilot-build-arm - < docker/Dockerfile
#
# Toolchain: the version ArduPilot pins in Tools/environment_install/install-prereqs-ubuntu.sh (x86_64).
# dfu-util: first-time flashing over the STM32 ROM DFU bootloader. Normal upload (--upload) is ArduPilot's
# Tools/scripts/uploader.py over serial, which needs pyserial (below).
# make: ChibiOS board builds (Tools/ardupilotwaf/chibios.py).
# gcc, libc6-dev: host tools built during a board build (AP_Scripting binding generator in 4.7).
# git: waf reads the version from it and picolibc.py resolves its submodule through it.
FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install --no-install-recommends -y \
        ca-certificates bzip2 git python3 python3-venv dfu-util make gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*

ADD --checksum=sha256:21134caa478bbf5352e239fbc6e2da3038f8d2207e089efc96c3b55f1edcd618 \
    https://firmware.ardupilot.org/Tools/STM32-tools/gcc-arm-none-eabi-10-2020-q4-major-x86_64-linux.tar.bz2 /tmp/arm.tar.bz2
RUN tar xjf /tmp/arm.tar.bz2 -C /opt && rm /tmp/arm.tar.bz2 \
    && ln -s /opt/gcc-arm-none-eabi-10-2020-q4-major /opt/arm-toolchain \
    && rm -rf /opt/arm-toolchain/share/doc /opt/arm-toolchain/share/gdb /opt/arm-toolchain/bin/arm-none-eabi-gdb*

ENV PATH="/opt/arm-toolchain/bin:$PATH"

# The venv build.sh uses in the container (it sets ARDUPILOT_VENV=/opt/venv there)
RUN python3 -m venv /opt/venv \
    && /opt/venv/bin/pip install --no-cache-dir empy==3.3.4 pymavlink intelhex setuptools future pyserial pexpect
