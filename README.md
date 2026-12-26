# Tailscale for MikroTik Container

Run [Tailscale](https://tailscale.com) in a [MikroTik RouterOS container](https://manual.mikrotik.com/docs/containers/), as a subnet router or exit node for the router's LAN. Both Tailscale and Headscale control servers are supported.

This is a fork of [Fluent-networks/tailscale-mikrotik](https://github.com/Fluent-networks/tailscale-mikrotik). Compared with the original it has:

* a **minimal image** of about 4.5 MB that fits routers with only internal flash, such as the hAP ax², and a **full** image with every Tailscale feature,
* images for **arm64, 32-bit ARM (ARMv7), ARMv5 and x86**, published on GitHub Container Registry as `ghcr.io/simonlonc/tailscale-mikrotik`,
* **automatic builds**: GitHub Actions checks every day for a new stable Tailscale release, builds it and publishes a GitHub release,
* a RouterOS script that **updates the container automatically**,
* a small **SSH client** (Dropbear) in the container,
* no Tailscale self-updates, which could fill the router's flash,
* license texts in every image and the GPL source code attached to every release.

Like the original, the project is meant for research and testing. The container can impact router performance: in the original project's test, an iperf run of 50 Mbps through the container used about 30% of a hAP ax³'s CPU. Read MikroTik's [container documentation](https://manual.mikrotik.com/docs/containers/) for the requirements, disclaimer and security risks.

## Documentation

* [Images](docs/images.md): image tags for each router CPU, what the default and full images contain
* [Router setup](docs/setup.md): requirements and step-by-step setup of a router as a subnet router
* [Tailscale options](docs/options.md): useful `TAILSCALE_ARGS` and `TAILSCALED_ARGS` such as `--accept-routes`, `--advertise-exit-node`, `--advertise-tags`, `--ssh`, and `AUTH_KEY` tips
* [Using the container](docs/usage.md): shell, Tailscale SSH, SSH client
* [Upgrading](docs/upgrading.md): automatic updates, or pulling the image again
* [Routing and site-to-site VPN](docs/routing.md): how traffic flows, giving tailnet devices access to the router's networks, connecting two sites, firewall rules, port forwarding and UPnP
* [Building](docs/building.md): GitHub Actions builds and releases, building locally, adding features
* [Troubleshooting](docs/troubleshooting.md): router storage filling up

The [original project's wiki](https://github.com/Fluent-networks/tailscale-mikrotik/wiki) has more site-to-site scenarios.

## Quick start

On a hAP ax² with RouterOS 7.22 or newer, after setting up the network and the environment variables ([Router setup](docs/setup.md), steps 1–5):

```
/disk add type=tmpfs tmpfs-max-size=16M
/container/config set registry-url=https://ghcr.io tmpdir=tmp1/pull
/container/add remote-image=simonlonc/tailscale-mikrotik:latest interface=veth1 envlists=tailscale mountlists=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=containers/tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

When `/container/print` shows the container extracted, start it, then approve its routes in the Tailscale console:

```
/container/start 0
```

To keep it up to date, see [Upgrading](docs/upgrading.md).

## Contributing

Suggestions, issues and pull requests are welcome in this repository.

## License

This project is a fork of [Fluent-networks/tailscale-mikrotik](https://github.com/Fluent-networks/tailscale-mikrotik) and, like the original, is licensed under the BSD 3-Clause License (see [LICENSE](LICENSE)). It is not affiliated with or endorsed by Fluent Networks, Tailscale Inc. or MikroTik.

The container images also contain third-party software under its own licenses: Tailscale and its Go modules (BSD-3-Clause, MIT, Apache-2.0 and others), BusyBox and iptables (GPL-2.0), musl (MIT) and Dropbear (MIT). [NOTICE](NOTICE) lists them. Every image includes the license texts in `/usr/share/licenses`, and every GitHub release has the source code of BusyBox, iptables, musl and Dropbear attached.
