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

The instructions below set up a router so that devices on your tailnet can reach the router's LAN. Site-to-site scenarios are described in the [original project's wiki](https://github.com/Fluent-networks/tailscale-mikrotik/wiki).

## Images

| Router CPU | Routers (examples) | Default | Full |
| --- | --- | --- | --- |
| arm64 | hAP ax², hAP ax³, RB5009 | `:latest`, `:<version>` | `:latest-full`, `:<version>-full` |
| 32-bit ARM (ARMv7) | hAP ac², hAP ac³, RB4011 | same tags as arm64 | same tags as arm64 |
| x86 | CHR, x86 | same tags as arm64 | same tags as arm64 |
| ARMv5 | models with the EN7562 CPU, e.g. hEX refresh | `:latest-armv5`, `:<version>-armv5` | `:latest-full-armv5`, `:<version>-full-armv5` |

For example `ghcr.io/simonlonc/tailscale-mikrotik:latest-full` or `ghcr.io/simonlonc/tailscale-mikrotik:1.106.8`. The arm64, ARMv7 and x86 images share their tags: a router pulling them gets the one that matches its CPU. MIPS routers can't run containers. The hAP ac² has only 16 MB of flash, so keep its container on a USB stick (`disk1`).

**Default image** (4–5 MB, depending on the CPU):

* `tailscale` and `tailscaled` are a single binary (`tailscale` is a symlink), built without the Tailscale features a subnet router or exit node doesn't need, and packed with UPX (LZMA).
* The image is `FROM scratch`: no Alpine, bash, OpenSSH, curl, jq or iproute2, just a small static [busybox](busybox.fragment) (`sh`, `ip`, `sysctl`, `vi`, `ping`, `wget`, ...), a static `iptables-legacy` and the Dropbear SSH client. CA root certificates are built into the binary.
* Included: subnet routes (`--advertise-routes`), exit node (`--advertise-exit-node`), `--accept-routes`, MagicDNS, direct (NAT traversal) connections, OAuth client secrets as `AUTH_KEY`, iptables firewall/SNAT.
* Left out: Tailscale SSH, Taildrop, Serve/Funnel, using an exit node (`--exit-node`), UPnP/NAT-PMP port mapping, Tailnet Lock and others.

**Full image** (9–12 MB, and more RAM): every Tailscale feature, including Tailscale SSH. Tailscale's self-update (`tailscale update`) is left out of both images: update by pulling a newer image instead.

Every GitHub release also has the images as files for `/container/add file=...`: `tailscale-arm64.tar`, `tailscale-armv7.tar`, `tailscale-armv5.tar`, `tailscale-amd64.tar` and the same four with `-full`.

## Requirements

* RouterOS 7 with the container package. RouterOS 7.22 or newer is recommended: the automatic updates need it, and the commands below use the property names of current RouterOS versions. If your RouterOS doesn't accept `envlists=`, `mountlists=` or `list=` (older versions), use `envlist=`, `mounts=` and `name=` instead.
* Storage: the default image fits the internal flash of routers like the hAP ax², the full image needs about 12 MB. When pulling, the image is downloaded to `tmpdir`, which can be a RAM disk (step 6).

## Router setup

The example has two subnets:

* 192.168.88.0/24: the default bridge with the LAN ports, routed to the tailnet
* 172.17.0.0/16: a bridge with a virtual ethernet (veth) interface for the container

The WAN interface is **ether1**, as in the default configuration.

1. Enable container mode. Within 5 minutes after the command, confirm it by pressing the reset or mode button, or by turning the power off. Afterwards `/system/device-mode/print` shows `container: yes`.

```
/system/device-mode/update container=yes
```

2. Create a veth interface for the container.

```
/interface/veth add name=veth1 address=172.17.0.2/16 gateway=172.17.0.1
```

3. Create a bridge for the container and add veth1 to it.

```
/interface/bridge add name=dockers
/ip/address add address=172.17.0.1/16 interface=dockers
/interface/bridge/port add bridge=dockers interface=veth1
```

4. Route the tailnet's addresses from the LAN to the container.

```
/ip/route/add dst-address=100.64.0.0/10 gateway=172.17.0.2
```

5. Add environment variables and a mount for Tailscale's state.

| Variable          | Description                                   | Comment                                      |
| ----------------- | --------------------------------------------- | -------------------------------------------- |
| AUTH_KEY          | Tailscale auth key, [OAuth client secret](https://tailscale.com/kb/1215/oauth-clients#registering-new-nodes-using-oauth-credentials) or Headscale pre-authenticated key | Generate it in the Tailscale console or with the Headscale CLI |
| ADVERTISE_ROUTES  | Comma-separated list of routes to advertise   |                                              |
| CONTAINER_GATEWAY | The container bridge (veth1) IP address on the router |                                      |
| LOGIN_SERVER      | Headscale login server                        | Only for a Headscale control server. Don't set it when using Tailscale |
| TAILSCALE_ARGS    | Additional arguments for `tailscale up`       | Optional. `--accept-routes` is needed to use the routes advertised by other subnet routers, `--netfilter-mode` controls how much iptables configuration Tailscale does, `--ssh` turns on Tailscale SSH (full image). See [tailscale up](https://tailscale.com/kb/1241/tailscale-up). |
| TAILSCALED_ARGS   | Additional arguments for `tailscaled`         | Optional                                     |
| STARTUP_SCRIPT    | Script to run in the container before tailscaled starts | Optional                         |
| RUNNING_SCRIPT    | Script to run in the container after tailscaled is running | Optional                      |
| TS_NO_LOGS_NO_SUPPORT | `true` turns off sending Tailscale's logs to Tailscale | Optional, full image. See Troubleshooting |
| PASSWORD          | Not used: there is no SSH server              | Use `/container/shell`, or Tailscale SSH with the full image |

Example for a Tailscale control server:
```
/container/envs
add list="tailscale" key="AUTH_KEY" value="tskey-xxxxxxxxxxxxxxxxxxxxxxxx"
add list="tailscale" key="ADVERTISE_ROUTES" value="192.168.88.0/24"
add list="tailscale" key="CONTAINER_GATEWAY" value="172.17.0.1"
add list="tailscale" key="TAILSCALE_ARGS" value="--accept-routes --advertise-exit-node"
```
Example for a Headscale control server:
```
/container/envs
add list="tailscale" key="AUTH_KEY" value="xxxxxxxxxxxxxxxxxxxxxxxxxxxx"
add list="tailscale" key="ADVERTISE_ROUTES" value="192.168.88.0/24"
add list="tailscale" key="CONTAINER_GATEWAY" value="172.17.0.1"
add list="tailscale" key="LOGIN_SERVER" value="http://headscale.example.com:8080"
add list="tailscale" key="TAILSCALE_ARGS" value="--accept-routes --advertise-exit-node"
```

The mount keeps Tailscale's state (the node's identity and keys) and `~/.ssh` outside the container, so they survive updates:

```
/container/mounts
add list="tailscale" src="/tailscale" dst="/var/lib/tailscale"
```

To run your own scripts at startup, put them where the container can read them, for example in `/var/lib/tailscale`, and set `STARTUP_SCRIPT` and/or `RUNNING_SCRIPT`. Scripts run with busybox `sh` (ash, which understands some bash extensions such as `[[ ]]` but has no arrays).

```
/container/envs
add list="tailscale" key="STARTUP_SCRIPT" value="/var/lib/tailscale/startup.sh"
add list="tailscale" key="RUNNING_SCRIPT" value="/var/lib/tailscale/running.sh"
```

6. Create the container from the registry (recommended, needed for automatic updates) or from a file.

6a. From the registry. On routers without external storage, such as the hAP ax², download into a RAM disk and extract to internal storage. The full image is about 12 MB, so the RAM disk must be bigger than that:

```
/disk add type=tmpfs tmpfs-max-size=16M
/container/config set registry-url=https://ghcr.io tmpdir=tmp1/pull

/container/add remote-image=simonlonc/tailscale-mikrotik:latest interface=veth1 envlists=tailscale mountlists=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=containers/tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

For the full image use `:latest-full`, on an ARMv5 router `:latest-armv5` or `:latest-full-armv5`. With a USB stick, use e.g. `tmpdir=disk1/pull` and `root-dir=disk1/containers/tailscale` instead. Current RouterOS also accepts the registry in the image name (`remote-image=ghcr.io/simonlonc/tailscale-mikrotik:latest`), so `registry-url` can stay as it is, for example when other containers come from Docker Hub.

6b. From a file. Download the `.tar` file for your router from the [latest release](https://github.com/simonlonc/tailscale-mikrotik/releases/latest) (or build it, see Building), and upload it to the router. On routers without external storage, upload it to a RAM disk (`/disk add type=tmpfs tmpfs-max-size=16M`, then upload to `tmp1/`):

```
/container/add file=tmp1/tailscale-arm64.tar interface=veth1 envlists=tailscale mountlists=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=containers/tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

RouterOS extracts the file to `root-dir`; delete the `.tar` file afterwards. A container created from a file can't be updated automatically.

The `cmd` parameter is required on RouterOS 7.22 and newer. To see the container's output in the router log, add `logging=yes`.

7. Start the container once `/container/print` shows it extracted, and check it in the Tailscale console.

```
/container/start 0
```

In the Tailscale console, check that the router is connected and approve its subnet routes (and exit node). Devices on your tailnet can now reach the router's LAN.

## Using the container

### Shell

```
/container/shell 0
```

### Tailscale SSH (full image)

Add `--ssh` to `TAILSCALE_ARGS`. The tailnet policy decides who may connect. The container has only the `root` user, so the policy has to allow `root`; `autogroup:nonroot` doesn't match anything there. The default policy lets you connect to your own untagged devices (`autogroup:self`) after a check in the browser. For a tagged node (an auth key created with a tag, or `--advertise-tags=tag:router` in `TAILSCALE_ARGS`), add a rule, for example:

```
"tagOwners": {
  "tag:router": ["autogroup:admin"],
},
"ssh": [
  {"action": "accept", "src": ["autogroup:member"], "dst": ["tag:router"], "users": ["root"]},
],
```

Then connect from a device on the tailnet with `ssh root@mikrotik` (the container's host name). See [Tailscale SSH](https://tailscale.com/kb/1193/tailscale-ssh).

### SSH client

Both images include the [Dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html) SSH client, so you can connect from the container to other machines, for example over your tailnet. Open a shell with `/container/shell 0` (or Tailscale SSH), then:

```
ssh user@server                  # asks for the password
ssh -p 2222 user@192.168.88.10   # another port
scp file.txt user@server:/tmp/   # copy a file
```

For key-based login, create a key once and add the printed public key (the `ssh-ed25519 ...` line) to `~/.ssh/authorized_keys` on the server:

```
dropbearkey -t ed25519 -f ~/.ssh/id_dropbear
```

`ssh` uses `~/.ssh/id_dropbear` automatically. An existing OpenSSH private key has to be converted first, for example `dropbearconvert openssh dropbear id_ed25519 ~/.ssh/id_dropbear`.

`~/.ssh` is stored in `/var/lib/tailscale/.ssh`, so with the `tailscale` mount from step 5 your keys and known hosts survive container updates.

## Upgrading

There are two ways to get a new version: a script on the router updates the container automatically, or you pull the image again yourself. Both need RouterOS 7.22 or newer and a container created from the registry (step 6a). Updating restarts the container, so Tailscale is offline for about half a minute. In the commands below, `0` is the container's number in `/container/print`.

### Option 1: automatic updates

[tailscale-update.rsc](tailscale-update.rsc), run every day by the scheduler, asks GitHub whether the repository the image comes from has a newer release than the container's image tag. If it has, the script sets the container's `remote-image` to the new version, and RouterOS stops the container, pulls the image and starts it again with the same settings. The script also:

* keeps the image variant: `1.106.7-full` becomes `1.106.8-full`, `-armv5` stays `-armv5`. A container on a `latest` tag is switched once to the matching version tag (`latest-full` to `1.106.8-full`), so `remote-image` shows what is installed and the container is only restarted when there is a new version,
* pulls the previous image again if the new version doesn't come up,
* starts the container if it is set to start on boot but isn't running, and pulls the image again if it is missing,
* deletes the `<root-dir>.backup` folders RouterOS leaves after a pull, which take as much flash as the container itself,
* doesn't pull when `/var/lib/tailscale` isn't a container mount (step 5), because Tailscale's identity and keys would be lost, or when there isn't enough free space.

1. Allow `fetch` and `scheduler` in device-mode. The script uses `/tool/fetch` to ask GitHub and the scheduler to run every day, and **home** device-mode blocks both. Within 5 minutes after the command, confirm it by pressing the reset or mode button, or by turning the power off. Afterwards `/system/device-mode/print` shows `fetch: yes` and `scheduler: yes`.

```
/system/device-mode/update fetch=yes scheduler=yes
```

2. Install the script and run it every day at 07:47:

```
/system/script/add name=tailscale-update source=([/tool/fetch url="https://raw.githubusercontent.com/simonlonc/tailscale-mikrotik/main/tailscale-update.rsc" output=user as-value]->"data")
/system/scheduler/add name=tailscale-update start-time=07:47:00 interval=1d on-event="/system/script/run tailscale-update"
```

3. Run it once by hand to see what it does:

```
/system/script/run tailscale-update
/log/print where message~"tailscale-update"
```

* The daily GitHub build starts at 04:17 UTC; 07:47 on the router leaves it time to finish (the router's clock must be right, e.g. with NTP).
* Put `no-auto-update` in a container's comment to leave that container alone.
* To get a newer version of the script later, run the first command of step 2 again with `/system/script/set tailscale-update source=...` instead of `add name=tailscale-update`.
* The script finds new versions only while the GitHub workflow keeps making releases (see Building).

### Option 2: pull the image again

If the container uses a `latest` tag (`latest`, `latest-full`, `latest-armv5`, `latest-full-armv5`), pull it again. RouterOS stops the container, downloads the image and starts it again with the same settings:

```
/container/repull 0
```

If it uses a version tag, set the new version instead, and RouterOS pulls it the same way:

```
/container/set 0 remote-image=simonlonc/tailscale-mikrotik:1.106.8
```

Afterwards delete the copy of the old files that RouterOS keeps next to the container's root-dir (here `containers/tailscale`):

```
/file/remove [find where name~"^containers/tailscale[.]backup"]
```

`/container/repull` restarts the container even when the image hasn't changed. New versions are listed on the [releases page](https://github.com/simonlonc/tailscale-mikrotik/releases); to get an email when one appears, use **Watch → Custom → Releases** on the repository.

On RouterOS before 7.22, remove the container and add it again (step 6).

## Building

### With GitHub Actions

The workflow in [.github/workflows/build.yml](.github/workflows/build.yml) builds the images on GitHub, so you don't need Docker. It runs:

* **daily**: if a new stable Tailscale version is out, it is built and published as a new GitHub release (e.g. `v1.106.8`) and the `latest` tags move to it. If there is nothing new, the run ends after a few seconds.
* on every push to `main` (rebuilds the current Tailscale version and refreshes that release's files; changes to only `README.md` or the `.rsc` router scripts don't start a build),
* manually from the **Actions** tab (**Build image** → **Run workflow**), where you can pick a Tailscale version and extra features. Runs with extra features build only one custom image with a tag like `:1.106.8-ssh-useexitnode`, don't move `latest` and don't make a release.

To run your own copy, fork this repository and enable Actions in the fork. The images then appear as `ghcr.io/<owner>/<repo>`: set the package visibility to **Public** in the package's settings on GitHub, so that routers can pull without credentials, and use `<owner>/<repo>` instead of `simonlonc/tailscale-mikrotik` in the commands above.

To get an email when a new release appears, use **Watch → Custom → Releases** on the repository. GitHub turns off scheduled workflows in public repositories after 60 days without activity; if that happens, re-enable the workflow in the **Actions** tab.

### Locally

`build.sh` uses [Docker Buildx](https://docs.docker.com/buildx/working-with-buildx/) and writes the image to **`tailscale.tar`**. Everything (Tailscale, busybox, iptables, musl, Dropbear) is downloaded and cross-compiled inside the build, so no local Go, Tailscale checkout or CPU emulation is needed.

```
./build.sh                                   # arm64, newest stable Tailscale
PLATFORM=linux/arm/v7 ./build.sh             # linux/arm64, linux/arm/v7, linux/arm/v5 or linux/amd64
TAILSCALE_VERSION=1.106.8 ./build.sh         # a specific Tailscale version
TS_ALL_FEATURES=true ./build.sh              # the full image
TS_EXTRA_FEATURES=ssh,useexitnode ./build.sh # the default image plus some features
```

The features of the default image are listed in `TS_FEATURES` in the [Dockerfile](Dockerfile); `go run ./cmd/featuretags --list` in the Tailscale source lists all of them. Each added feature makes the image bigger.

## Troubleshooting

### Router storage keeps filling up

Older **full** images could update Tailscale by themselves: when auto-updates were turned on for the tailnet, or when someone used a device's update option in the Tailscale admin console. Such an update downloads Tailscale's official package into the container and replaces the image's small binaries with the official ones, around 60 MB, which can fill a router's flash. Current images can't do this: Tailscale knows it runs in a container, and the full image is built without the self-update feature. To update Tailscale, update the image (see Upgrading).

To check a running container, open a shell with `/container/shell 0`:

```
ls -la /usr/local/bin       # tailscale should be a link to tailscaled
du -sh /tmp /usr/local/bin /var/lib/tailscale
```

If `tailscale` is a separate large file, or `tailscaled` is much bigger than in the image (about 4 MB default, 10 MB full), a self-update has replaced them. Remove the container, make sure its root-dir folder is gone from the router's files, and add it again from the current image.

Other things that take flash:

* `<root-dir>.backup` folders (e.g. `containers/tailscale.backup`): RouterOS keeps the previous files of a container there after `/container/repull` or a change of `remote-image`. They are not needed once the container runs; remove them with `/file/remove [find where name~"^containers/tailscale[.]backup"]` (use your root-dir). The automatic update script does this by itself,
* an uploaded `.tar` image file: delete it once the container is created, or upload it to a RAM disk (step 6b),
* the download folder set with `/container/config tmpdir=` when pulling images; a RAM disk works there too,
* the full image keeps Tailscale's logs in `/var/lib/tailscale` until they are uploaded to Tailscale. That is normally small, but can grow to about 100 MB if uploading stops working. To turn off Tailscale's log uploading and this buffer, add `TS_NO_LOGS_NO_SUPPORT` with the value `true` to the container's environment; Tailscale support then can't see this node's logs.

## Contributing

Suggestions, issues and pull requests are welcome in this repository.

## License

This project is a fork of [Fluent-networks/tailscale-mikrotik](https://github.com/Fluent-networks/tailscale-mikrotik) and, like the original, is licensed under the BSD 3-Clause License (see [LICENSE](LICENSE)). It is not affiliated with or endorsed by Fluent Networks, Tailscale Inc. or MikroTik.

The container images also contain third-party software under its own licenses: Tailscale and its Go modules (BSD-3-Clause, MIT, Apache-2.0 and others), BusyBox and iptables (GPL-2.0), musl (MIT) and Dropbear (MIT). [NOTICE](NOTICE) lists them. Every image includes the license texts in `/usr/share/licenses`, and every GitHub release has the source code of BusyBox, iptables, musl and Dropbear attached.
