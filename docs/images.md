# Images

The images are on GitHub Container Registry as `ghcr.io/simonlonc/tailscale-mikrotik`, in two variants for each router CPU: **default** (small) and **full** (every Tailscale feature). A new version is published when Tailscale releases one (see [Building](building.md)).

| Router CPU | Routers (examples) | Default | Full |
| --- | --- | --- | --- |
| arm64 | hAP ax², hAP ax³, RB5009 | `:latest`, `:<version>` | `:latest-full`, `:<version>-full` |
| 32-bit ARM (ARMv7) | hAP ac², hAP ac³, RB4011 | same tags as arm64 | same tags as arm64 |
| x86 | CHR, x86 | same tags as arm64 | same tags as arm64 |
| ARMv5 | models with the EN7562 CPU, e.g. hEX refresh | `:latest-armv5`, `:<version>-armv5` | `:latest-full-armv5`, `:<version>-full-armv5` |

For example `ghcr.io/simonlonc/tailscale-mikrotik:latest-full` or `ghcr.io/simonlonc/tailscale-mikrotik:1.106.8`. The arm64, ARMv7 and x86 images share their tags: a router pulling them gets the one that matches its CPU. MIPS routers can't run containers. The hAP ac² has only 16 MB of flash, so keep its container on a USB stick (`disk1`).

**Default image** (4–5 MB, depending on the CPU):

* `tailscale` and `tailscaled` are a single binary (`tailscale` is a symlink), built without the Tailscale features a subnet router or exit node doesn't need, and packed with UPX (LZMA).
* The image is `FROM scratch`: no Alpine, bash, OpenSSH, curl, jq or iproute2, just a small static [busybox](../busybox.fragment) (`sh`, `ip`, `sysctl`, `vi`, `ping`, `wget`, ...), a static `iptables-legacy` and the Dropbear SSH client. CA root certificates are built into the binary.
* Included: subnet routes (`--advertise-routes`), exit node (`--advertise-exit-node`), `--accept-routes`, MagicDNS, direct (NAT traversal) connections, OAuth client secrets as `AUTH_KEY`, iptables firewall/SNAT.
* Left out: Tailscale SSH, Taildrop, Serve/Funnel, using an exit node (`--exit-node`), UPnP/NAT-PMP port mapping, Tailnet Lock and others.

**Full image** (9–12 MB, and more RAM): every Tailscale feature, including Tailscale SSH. Tailscale's self-update (`tailscale update`) is left out of both images: update by pulling a newer image instead.

Every GitHub release also has the images as files for `/container/add file=...` ([step 6b](setup.md#6b-from-a-file)): `tailscale-arm64.tar`, `tailscale-armv7.tar`, `tailscale-armv5.tar`, `tailscale-amd64.tar` and the same four with `-full`.
