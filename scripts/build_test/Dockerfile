# Toolchain images for scripts/build_test.sh, mirroring .github/workflows/build-test.yml.
FROM ubuntu:24.04 AS linux

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential ca-certificates clang cmake curl git \
    libayatana-appindicator3-dev libgtk-3-dev liblzma-dev lld llvm \
    ninja-build pkg-config sudo unzip wget xz-utils zip \
  && rm -rf /var/lib/apt/lists/*

# usage: fetch <output> <url>, resuming dropped downloads
RUN printf '#!/bin/sh\nexec curl -fsSL --connect-timeout 15 --speed-limit 1000 --speed-time 30 --retry 8 --retry-max-time 600 --retry-all-errors --retry-delay 2 -C - -o "$1" "$2"\n' > /usr/local/bin/fetch \
  && chmod +x /usr/local/bin/fetch

# Same protoc line as the arduino/setup-protoc default.
ARG PROTOC_VERSION=23.4
RUN fetch /tmp/protoc.zip "https://github.com/protocolbuffers/protobuf/releases/download/v${PROTOC_VERSION}/protoc-${PROTOC_VERSION}-linux-x86_64.zip" \
  && unzip -q /tmp/protoc.zip -d /usr/local bin/protoc 'include/*' \
  && rm /tmp/protoc.zip

ARG FLUTTER_VERSION
RUN test -n "$FLUTTER_VERSION" \
  && fetch /tmp/flutter.tar.xz "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
  && tar -xJf /tmp/flutter.tar.xz -C /opt \
  && rm /tmp/flutter.tar.xz \
  && git config --global --add safe.directory '*'
ENV PATH="/opt/flutter/bin:${PATH}"
RUN flutter config --no-analytics --enable-linux-desktop && flutter precache --linux

WORKDIR /src


FROM linux AS android

RUN apt-get update && apt-get install -y --no-install-recommends openjdk-17-jdk-headless \
  && rm -rf /var/lib/apt/lists/*
ENV JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64

# Keep in step with go-version in the workflows.
ARG GO_VERSION=1.26.0
RUN fetch /tmp/go.tar.gz "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" \
  && tar -xzf /tmp/go.tar.gz -C /usr/local \
  && rm /tmp/go.tar.gz
ENV GOPATH=/root/go
ENV PATH="/usr/local/go/bin:/root/go/bin:${PATH}"

# Carries the proxy settings for sdkmanager, empty without a proxy.
ARG JAVA_TOOL_OPTIONS
ARG CMDLINE_TOOLS=17093898
ENV ANDROID_HOME=/opt/android-sdk
# The NDK and compileSdk versions come from the Flutter release itself.
RUN mkdir -p "$ANDROID_HOME/cmdline-tools" \
  && fetch /tmp/tools.zip "https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS}_latest.zip" \
  && unzip -q /tmp/tools.zip -d "$ANDROID_HOME/cmdline-tools" \
  && mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest" \
  && rm /tmp/tools.zip \
  && sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" \
  && ext=/opt/flutter/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt \
  && ndk="$(sed -n 's/.*ndkVersion: String = "\(.*\)"/\1/p' "$ext")" \
  && api="$(sed -n 's/.*compileSdkVersion: Int = \([0-9]*\).*/\1/p' "$ext")" \
  && (yes || true) | "$sdkmanager" --licenses > /dev/null \
  && "$sdkmanager" "platform-tools" "platforms;android-31" "platforms;android-34" \
    "platforms;android-35" "platforms;android-36" "platforms;android-${api}" \
    "build-tools;35.0.0" "ndk;${ndk}" > /dev/null \
  && ln -s "$ANDROID_HOME/ndk/${ndk}" /opt/android-ndk
ENV ANDROID_NDK_HOME=/opt/android-ndk
RUN flutter precache --android
