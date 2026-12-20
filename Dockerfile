# syntax=docker/dockerfile:1
# Copyright (c) 2020 Fluent Networks Inc & AUTHORS All rights reserved.
# Use of this source code is governed by a BSD-style
# license that can be found in the LICENSE file.

############################################################################
#
# WARNING: Tailscale is not yet officially supported in Docker,
# Kubernetes, etc.
#
# It might work, but we don't regularly test it, and it's not as polished as
# our currently supported platforms. This is provided for people who know
# how Tailscale works and what they're doing.
#
# Our tracking bug for officially support container use cases is:
#    https://github.com/tailscale/tailscale/issues/504
#
# Also, see the various bugs tagged "containers":
#    https://github.com/tailscale/tailscale/labels/containers
#
############################################################################
#
# Minimal image (~4.4 MB) for routers with little flash, e.g. hAP ax2.
# Platforms: linux/arm64, linux/arm/v7, linux/arm/v5, linux/amd64
#  - tailscale and tailscaled are ONE binary (tailscale is a symlink), built
#    with every feature a subnet router / exit node doesn't need compiled out
#    (see TS_FEATURES), then packed with UPX (LZMA)
#  - no Alpine, bash, openssh, curl, jq or iproute2: FROM scratch with a small
#    static busybox (sh, ip, sysctl, vi, ping, ...), a static iptables-legacy
#    and the Dropbear SSH client (ssh, scp)
#  - CA roots are embedded in the binary instead of shipping /etc/ssl
#  - license texts of everything inside are in /usr/share/licenses (see NOTICE)
#
############################################################################

ARG GO_VERSION=1.27
ARG ALPINE_VERSION=3.22
ARG UBUNTU_VERSION=24.04

# --- 1. tailscale: cross-compiled natively on the build machine -------------
FROM --platform=$BUILDPLATFORM golang:${GO_VERSION}-alpine AS tailscale
RUN apk add --no-cache git upx
ENV CGO_ENABLED=0 GOTOOLCHAIN=auto

ARG TAILSCALE_VERSION=1.104.2
RUN git -c advice.detachedHead=false clone --depth 1 \
      --branch v${TAILSCALE_VERSION} https://github.com/tailscale/tailscale.git /src
WORKDIR /src

# Features to keep; everything else is compiled out.
# List all features with: go run ./cmd/featuretags --list
#   cli               - tailscale CLI inside the tailscaled binary
#   osrouter,iptables - kernel TUN + routes + iptables (RouterOS has no nftables)
#   nattraversal      - direct UDP connections (otherwise everything uses DERP)
#   advertiseroutes, advertiseexitnode, useroutes (--accept-routes)
#   ipnbus            - needed by "tailscale up"
#   oauthkey          - AUTH_KEY may be an OAuth client secret
#   dns, bakedroots
ARG TS_FEATURES=cli,osrouter,iptables,nattraversal,advertiseroutes,advertiseexitnode,useroutes,ipnbus,oauthkey,dns,bakedroots
# Extra features on top of the list above, e.g. "ssh,useexitnode,portmapper".
ARG TS_EXTRA_FEATURES=
# "true" builds with every Tailscale feature instead (the "full" image),
# except those in TS_ALL_FEATURES_EXCEPT:
#   clientupdate - self-update. In a container it would download Tailscale's
#                  official package and write the big, uncompressed binaries
#                  into the container's root-dir, filling the router's flash
#                  (and it can't restart tailscaled). Update the image instead.
ARG TS_ALL_FEATURES=false
ARG TS_ALL_FEATURES_EXCEPT=clientupdate

# Embed Mozilla CA roots, used only when the image has no CA bundle (it has none).
RUN printf 'package main\n\nimport _ "golang.org/x/crypto/x509roots/fallback"\n' \
      > cmd/tailscaled/fallbackroots.go

COPY scripts/collect-go-licenses.sh /usr/local/bin/
ARG TARGETARCH
ARG TARGETVARIANT
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    set -e; \
    eval "$(go run ./cmd/mkversion)"; \
    KNOWN="$(go run ./cmd/featuretags --list)"; \
    if [ "$TS_ALL_FEATURES" = true ]; then \
      FEATURES="$(echo "$KNOWN" | sed -n 's/^ *\([a-z0-9_]*\): .*/\1/p' \
        | grep -vxF "$(echo "$TS_ALL_FEATURES_EXCEPT" | tr ',' '\n')" | tr '\n' ',' | sed 's/,$//')"; \
    else \
      FEATURES="${TS_FEATURES}${TS_EXTRA_FEATURES:+,$TS_EXTRA_FEATURES}"; \
    fi; \
    echo "Tailscale features: $FEATURES"; \
    for f in $(echo "$FEATURES" | tr , ' '); do \
      echo "$KNOWN" | grep -q "^ *$f: " || { echo "Unknown Tailscale feature: $f" >&2; exit 1; }; \
    done; \
    TAGS="$(go run ./cmd/featuretags --min --add=$FEATURES)"; \
    # ts_package_container: tell Tailscale it runs in a container. RouterOS
    # containers aren't detected otherwise, and then a tailnet-wide
    # "auto-update" setting would apply to this node.
    TAGS="$TAGS,ts_package_container"; \
    if [ "$TARGETARCH" = arm ]; then export GOARM="${TARGETVARIANT#v}"; fi; \
    GOOS=linux GOARCH=$TARGETARCH go build -trimpath -tags="$TAGS" \
      -ldflags="-s -w -buildid= \
        -X tailscale.com/version.longStamp=$VERSION_LONG \
        -X tailscale.com/version.shortStamp=$VERSION_SHORT" \
      -o /out/tailscaled ./cmd/tailscaled; \
    sh /usr/local/bin/collect-go-licenses.sh /out/tailscaled /out/licenses/go-modules; \
    upx --lzma --best /out/tailscaled

# --- 2a. source code for musl, busybox and iptables -----------------------
# Downloaded once per build, with retries, fallback mirrors and SHA-256
# checks (see scripts/fetch-sources.sh).
FROM --platform=$BUILDPLATFORM ubuntu:${UBUNTU_VERSION} AS sources
RUN set -e; \
    apt-get update -q; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
      curl ca-certificates; \
    rm -rf /var/lib/apt/lists/*
COPY scripts/fetch-sources.sh /usr/local/bin/
RUN sh /usr/local/bin/fetch-sources.sh /src

# --- 2. static busybox + iptables-legacy, cross-compiled with musl ---------
# Cross-compiling (instead of building on an emulated target) is faster and
# also covers ARMv5, for which there is no Alpine image.
FROM --platform=$BUILDPLATFORM ubuntu:${UBUNTU_VERSION} AS tools
ARG TARGETARCH
ARG TARGETVARIANT
RUN set -e; \
    case "$TARGETARCH$TARGETVARIANT" in \
      amd64*) T=x86_64-linux-gnu;    D=amd64; F="" ;; \
      arm64*) T=aarch64-linux-gnu;   D=arm64; F="" ;; \
      armv7)  T=arm-linux-gnueabihf; D=armhf; F="" ;; \
      armv5)  T=arm-linux-gnueabi;   D=armel; F="-march=armv5t -marm -mfloat-abi=soft" ;; \
      *) echo "Unsupported platform: $TARGETARCH/$TARGETVARIANT" >&2; exit 1 ;; \
    esac; \
    printf 'T=%s\nF="%s"\n' "$T" "$F" > /target.env; \
    apt-get update -q; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
      gcc libc6-dev make bzip2 xz-utils pkgconf \
      "gcc-$(echo "$T" | tr _ -)" "linux-libc-dev-$D-cross"; \
    rm -rf /var/lib/apt/lists/*

COPY --from=sources /src/ /src/
COPY busybox.fragment /src/
WORKDIR /src

# musl for the target, plus a "target-cc" compiler wrapper. It always links
# statically, so configure's link tests behave like the real (static) builds;
# otherwise they fail on 32-bit ARM, where libgcc needs raise() from libc.
RUN set -e; . /target.env; \
    tar xzf musl-1.2.5.tar.gz; cd musl-1.2.5; \
    ./configure --target="$T" CROSS_COMPILE="$T-" CFLAGS="-Os $F" \
      --prefix=/opt/musl --disable-shared --enable-wrapper=gcc >/dev/null; \
    make -j"$(nproc)" >/dev/null; make install >/dev/null; \
    test -x /opt/musl/bin/musl-gcc || { echo "musl-gcc wrapper was not built" >&2; exit 1; }; \
    install -D -m 644 COPYRIGHT /out/usr/share/licenses/musl/COPYRIGHT; \
    cp -r "/usr/$T/include/linux" "/usr/$T/include/asm" "/usr/$T/include/asm-generic" \
      /opt/musl/include/; \
    printf '#!/bin/sh\nexec /opt/musl/bin/musl-gcc %s -static "$@"\n' "$F" > /usr/local/bin/target-cc; \
    chmod 755 /usr/local/bin/target-cc

RUN set -e; . /target.env; \
    tar xjf busybox-1.37.0.tar.bz2; cd busybox-1.37.0; \
    make allnoconfig >/dev/null; \
    grep -E '^(# )?CONFIG_' ../busybox.fragment | while IFS= read -r line; do \
      k=$(echo "$line" | grep -o 'CONFIG_[A-Z0-9_]*'); \
      sed -i "/^# $k is not set\$/d; /^$k=/d" .config; \
      echo "$line" >> .config; \
    done; \
    yes '' | make oldconfig >/dev/null; \
    make -j"$(nproc)" CROSS_COMPILE="$T-" CC=target-cc busybox busybox.links; \
    install -D -m 755 busybox /out/bin/busybox; \
    install -D -m 644 LICENSE /out/usr/share/licenses/busybox/LICENSE; \
    cp busybox.links /out/busybox.links

RUN set -e; . /target.env; \
    tar xJf iptables-1.8.11.tar.xz; cd iptables-1.8.11; \
    ./configure --host="$T" CC=target-cc CFLAGS="-Os -ffunction-sections -fdata-sections" \
      --prefix=/usr --sysconfdir=/etc --enable-static --disable-shared \
      --disable-nftables --disable-libipq --disable-bpf-compiler \
      --disable-nfsynproxy --disable-connlabel --disable-libnfnetlink \
      --disable-devel --disable-largefile; \
    make -j"$(nproc)" LDFLAGS="-all-static -Wl,--gc-sections"; \
    mkdir -p /out/usr/sbin; \
    install -D -m 644 COPYING /out/usr/share/licenses/iptables/COPYING; \
    "$T-strip" -o /out/usr/sbin/xtables-legacy-multi iptables/xtables-legacy-multi

# Dropbear SSH client only (ssh, scp, dropbearkey, dropbearconvert in one binary)
RUN set -e; . /target.env; \
    tar xjf dropbear-2026.94.tar.bz2; cd dropbear-2026.94; \
    ./configure --host="$T" CC=target-cc \
      CFLAGS="-Os -ffunction-sections -fdata-sections" LDFLAGS="-Wl,--gc-sections" \
      LTM_CFLAGS="-Os" \
      --enable-static --enable-bundled-libtom --disable-zlib --disable-syslog \
      --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx \
      --disable-pututline --disable-pututxline; \
    make -j"$(nproc)" PROGRAMS="dbclient dropbearkey dropbearconvert scp" MULTI=1 STATIC=1; \
    mkdir -p /out/usr/bin; \
    "$T-strip" -o /out/usr/bin/dropbearmulti dropbearmulti; \
    install -D -m 644 LICENSE /out/usr/share/licenses/dropbear/LICENSE

# --- 3. assemble the root filesystem ----------------------------------------
FROM --platform=$BUILDPLATFORM alpine:${ALPINE_VERSION} AS assemble
RUN apk add --no-cache upx
COPY --from=tools /out/ /rootfs/
COPY --from=tailscale /out/tailscaled /rootfs/usr/local/bin/tailscaled
COPY --from=tailscale /out/licenses/ /rootfs/usr/share/licenses/
COPY LICENSE /rootfs/usr/share/licenses/tailscale-mikrotik/LICENSE
COPY NOTICE /rootfs/usr/share/licenses/NOTICE
COPY tailscale.sh /rootfs/usr/local/bin/tailscale.sh
WORKDIR /rootfs
RUN set -e; \
    upx --lzma --best bin/busybox usr/sbin/xtables-legacy-multi usr/bin/dropbearmulti; \
    for l in $(cat busybox.links); do \
      mkdir -p ".${l%/*}"; ln -s /bin/busybox ".$l"; \
    done; \
    rm busybox.links; \
    for a in iptables iptables-save iptables-restore \
             ip6tables ip6tables-save ip6tables-restore \
             iptables-legacy iptables-legacy-save iptables-legacy-restore \
             ip6tables-legacy ip6tables-legacy-save ip6tables-legacy-restore; do \
      ln -s xtables-legacy-multi usr/sbin/$a; \
    done; \
    ln -s tailscaled usr/local/bin/tailscale; \
    for a in ssh dbclient scp dropbearkey dropbearconvert; do \
      ln -s dropbearmulti usr/bin/$a; \
    done; \
    chmod 755 usr/local/bin/tailscale.sh; \
    mkdir -p etc root tmp run var/lib/tailscale proc sys dev; \
    chmod 700 root; chmod 1777 tmp; ln -s ../run var/run; \
    ln -s /var/lib/tailscale/.ssh root/.ssh; \
    printf 'root:x:0:0:root:/root:/bin/sh\nnobody:x:65534:65534:nobody:/:/bin/false\n' > etc/passwd; \
    printf 'root:x:0:root\nnobody:x:65534:\n' > etc/group; \
    printf 'hosts: files dns\n' > etc/nsswitch.conf; \
    printf '127.0.0.1\tlocalhost\n::1\tlocalhost\n' > etc/hosts; \
    # identical license texts (e.g. one per golang.org/x module) become symlinks
    mkdir /tmp/seen; cd usr/share/licenses; \
    find . -type f | sort | while read -r f; do \
      h=$(sha256sum "$f" | cut -d' ' -f1); \
      if [ -e "/tmp/seen/$h" ]; then \
        ln -sf "/usr/share/licenses/$(cat "/tmp/seen/$h")" "$f"; \
      else \
        echo "${f#./}" > "/tmp/seen/$h"; \
      fi; \
    done

# --- 4. final image -----------------------------------------------------------
FROM scratch
COPY --from=assemble /rootfs/ /
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
CMD ["/usr/local/bin/tailscale.sh"]
