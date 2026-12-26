# Tailscale for Mikrotik Container

This project provides build and configuration information to run [Tailscale](https://tailscale.com) in [Mikrotik Container](https://help.mikrotik.com/docs/display/ROS/Container). Container is Mikrotik's own implementation of Docker(TM), allowing users to run containerized environments within RouterOS.

This project is only recommended for research and testing purposes. Note the container can impact router performance: running a IPerf test of 50 Mbps via the container on a Mikrotik hAP ax3 consumes ~30% of the router's CPU.

The instructions below assume a use case for tailscale-enabled hosts accessing a router connected LAN subnet. Both Tailscale and Headscale control servers are supported.

Other site to site scenarios are outlined in the [project wiki](https://github.com/Fluent-networks/tailscale-mikrotik/wiki).

## Minimal image

The image is built to fit routers with small internal flash such as the hAP ax2: the arm64 image is about **4.4 MB** (the image tar and the extracted container are both that size).

* `tailscale` and `tailscaled` are a single binary (`tailscale` is a symlink), built with every Tailscale feature a subnet router / exit node does not need compiled out, then packed with UPX (LZMA).
* There is no Alpine, bash, OpenSSH, curl, jq or iproute2. The image is `FROM scratch` with a small static [busybox](busybox.fragment) (`sh`, `ip`, `sysctl`, `vi`, `ping`, `wget`, ...) and a static `iptables-legacy`.
* CA root certificates are embedded in the binary instead of shipping `/etc/ssl`.

Images are built for these router CPUs:

| Image | Routers (examples) | Notes |
| --- | --- | --- |
| arm64 | hAP ax², hAP ax³, RB5009 | |
| arm (32-bit, ARMv7) | hAP ac², hAP ac³, RB4011 | hAP ac² has only 16 MB of flash: keep the container on a USB stick (`disk1`) |
| armv5 (32-bit, ARMv5) | models with the EN7562 CPU, e.g. hEX refresh | separate `-armv5` image tags |
| amd64 | CHR, x86 | |

MIPS routers can't run containers.

Kept features: subnet routes (`--advertise-routes`), exit node (`--advertise-exit-node`), `--accept-routes`, MagicDNS, direct (NAT traversal) connections, OAuth client secrets as `AUTH_KEY`, iptables firewall/SNAT. Compiled out include Tailscale SSH, Taildrop, Serve/Funnel, using an exit node (`--exit-node`), UPnP/NAT-PMP port mapping, Tailnet Lock and `tailscale update`. To add any of them back, append its name to `TS_FEATURES` in the [Dockerfile](Dockerfile) (`go run ./cmd/featuretags --list` in the tailscale source lists them all); each adds some size.

There is also a **full** image with every Tailscale feature (about 9–12 MB instead of 4–5 MB, and more RAM). Locally: `TS_ALL_FEATURES=true ./build.sh`.

## Requirements

The Mikrotik Container package is compatible with ARM, ARM64 and x86 architectures and the router must be be running RouterOS v7.6 or later. Refer to the [Mikrotik Container documentation](https://help.mikrotik.com/docs/display/ROS/Container) for recommendations, disclaimer and security risks. 

## Instructions

The example container runs as a [tailscale subnet router](https://tailscale.com/kb/1019/subnets/) on a Mikrotik hAP ac3. There are two subnets configured:

* 192.168.88.0/24: the default bridge with physical LAN interface ports, routed to the tailscale network
* 172.17.0.0/16: the docker bridge with a virtual ethernet (veth) interface port for the container

A WAN interface is configured as per default configuration on **ether1** for connectivity to the Tailscale Network. 

Note storage of the docker image on the router uses a USB drive mounted as **disk1** due to the limited storage available on router. To configure storage devices see the [Mikrotik Disks guide](https://help.mikrotik.com/docs/display/ROS/Disks).

### Build the Docker Image

**Note**: this step is only required if you are uploading a tar image file to your router as per Configuration Step 6b.

The build script uses [Docker Buildx](https://docs.docker.com/buildx/working-with-buildx/). Everything (Tailscale, busybox, iptables) is cloned and cross-compiled inside the build, so no local Go, tailscale checkout or CPU emulation is needed.

1. In `build.sh` set the PLATFORM shell script variable as required for the target router CPU (or run e.g. `PLATFORM=linux/arm/v7 ./build.sh`) - see [https://mikrotik.com/products/matrix](https://mikrotik.com/products/matrix)

2. Run `./build.sh` to build the image. The build process will generate a container image archive file **`tailscale.tar`**

By default `build.sh` builds the latest stable Tailscale release. To build a specific version, run e.g. `TAILSCALE_VERSION=1.104.2 ./build.sh`. To add Tailscale features, run e.g. `TS_EXTRA_FEATURES=ssh,useexitnode ./build.sh`.

### Build with GitHub Actions

The workflow in [.github/workflows/build.yml](.github/workflows/build.yml) builds the image on GitHub for arm64, arm/v7 and amd64, so you don't need Docker locally. In a fork of this repository, enable Actions; the workflow then runs:

* **daily**: if a new stable Tailscale version is out, it is built and published as a new GitHub release (e.g. `v1.104.2`). If there is nothing new, the run ends after a few seconds.
* on every push to `main` (rebuilds the current Tailscale version and refreshes that release's files; changes to only `README.md` or the `.rsc` router scripts don't start a build),
* manually from the **Actions** tab (**Build image** → **Run workflow**), where you can pick a Tailscale version and extra features.

Each build produces two variants of the image, **default** (the small one described above) and **full** (every Tailscale feature):

| Router CPU | Default | Full |
| --- | --- | --- |
| arm64, 32-bit ARM (ARMv7), x86 | `:latest`, `:<version>` | `:latest-full`, `:<version>-full` |
| ARMv5 (EN7562 CPU, e.g. hEX refresh) | `:latest-armv5`, `:<version>-armv5` | `:latest-full-armv5`, `:<version>-full-armv5` |

* The images are on GitHub Container Registry as `ghcr.io/<owner>/<repo>:<tag>`. The tags in the first row are multi-architecture images, so a router pulling them gets the arm64, arm (ARMv7) or amd64 variant that matches its CPU automatically. For a router to pull without credentials, set the package visibility to **Public** under the package's settings on GitHub.
* `tailscale-arm64.tar`, `tailscale-armv7.tar`, `tailscale-armv5.tar`, `tailscale-amd64.tar` and the same four with `-full` (e.g. `tailscale-arm64-full.tar`) are attached to the GitHub release (and to the workflow run), for Step 6b/6c.
* Manual runs with extra features build only one custom image with a tag like `:1.104.2-ssh-useexitnode`, don't move `latest` and don't make a release.

To get an email when a new release appears, use **Watch → Custom → Releases** on the repository. GitHub turns off scheduled workflows in public repositories after 60 days without activity; if that happens, re-enable the workflow in the **Actions** tab.

### Configure the Router

This section follows the Mikrotik Container documentation with additional steps to route the LAN subnet via the tailscale container.


1. Enable container mode, and reboot.

```
/system/device-mode/update container=yes
```

2. Create a veth interface for the container.

```
/interface/veth add name=veth1 address=172.17.0.2/16 gateway=172.17.0.1
```

3. Create a bridge for the container and add veth1 as a port.

```
/interface/bridge add name=dockers
/ip/address add address=172.17.0.1/16 interface=dockers
/interface/bridge/port add bridge=dockers interface=veth1
```

4. Enable routing from the LAN to the Tailscale Network 

```
/ip/route/add dst-address=100.64.0.0/10 gateway=172.17.0.2
```

5. Add environment variables and container mount

| Variable          | Description                                   | Comment                                      |
| ----------------- | --------------------------------------------- | -------------------------------------------- |
| PASSWORD          | Not used: the minimal image has no SSH server  | Use `/container/shell` on the router         |
| AUTH_KEY          | Tailscale non-reusable key, [Oauth secret](https://tailscale.com/kb/1215/oauth-clients#registering-new-nodes-using-oauth-credentials) or Headscale pre-authenticated key                       | Generate from the Tailscale console or Headscale CLI         |
| ADVERTISE_ROUTES  | Comma-separated list of routes to advertise   |                                              |
| CONTAINER_GATEWAY | The container bridge (veth1) IP address on the router |                                              |
| LOGIN_SERVER      | Headscale login server                        | Only required for Headscale control server. Do not set if using Tailscale       |
| UPDATE_TAILSCALE      | Not used: update by building or pulling a newer image          |       |
| TAILSCALE_ARGS    | Additional arguments passed to tailscale      | Optional. Note:<br/> ```--accept-routes``` is required to accept the advertised routes of the other subnet routers.<br/> ```--netfilter-mode``` controls the degree of firewall configuration using iptables. See [tailscale up](https://tailscale.com/kb/1241/tailscale-up). |
| TAILSCALED_ARGS   | Additional arguments passed to tailscaled     | Optional                                     |
| STARTUP_SCRIPT    | Extra script to execute in container before tailscaled | Optional |
| RUNNING_SCRIPT    | Extra script to execute in container after tailscaled is running | Optional |

Example Tailscale control server configuration:
```
/container/envs
add list="tailscale" key="AUTH_KEY" value="tskey-xxxxxxxxxxxxxxxxxxxxxxxx"
add list="tailscale" key="ADVERTISE_ROUTES" value="192.168.88.0/24"
add list="tailscale" key="CONTAINER_GATEWAY" value="172.17.0.1"
add list="tailscale" key="TAILSCALE_ARGS" value="--accept-routes --advertise-exit-node"
```
Example Headscale control server configuration:
```
/container/envs
add list="tailscale" key="AUTH_KEY" value="xxxxxxxxxxxxxxxxxxxxxxxxxxxx"
add list="tailscale" key="ADVERTISE_ROUTES" value="192.168.88.0/24"
add list="tailscale" key="CONTAINER_GATEWAY" value="172.17.0.1"
add list="tailscale" key="LOGIN_SERVER" value="http://headscale.example.com:8080"
add list="tailscale" key="TAILSCALE_ARGS" value="--accept-routes --advertise-exit-node"
```

Define the the mount as per below.

```
/container mounts
add name="tailscale" src="/tailscale" dst="/var/lib/tailscale" 
```

It's possible to execute extra scripts during container startup. To do this, firstly make sure that script(s) are accessible inside
container, for example in `/var/lib/tailscale` folder. 

Scripts are run with busybox `sh` (ash with bash-compatible extensions such as `[[ ]]`; there are no bash arrays).

Then add `STARTUP_SCRIPT` and/or `RUNNING_SCRIPT` environment variables:

```
/container/envs
add list="tailscale" key="STARTUP_SCRIPT" value="/var/lib/tailscale/startup.sh"
add list="tailscale" key="RUNNING_SCRIPT" value="/var/lib/tailscale/running.sh"
```

6. Create the container

The container can be created via the container registry (Step 6a) or using the `tailscale.tar` file generated by building the Docker image locally (Step 6b or 6c).

6a. Container registry

Configure the registry URL and add the container.

```
/container/config 
set registry-url=https://ghcr.io tmpdir=disk1/pull

/container add remote-image=fluent-networks/tailscale-mikrotik:latest interface=veth1 envlist=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=disk1/containers/tailscale mounts=tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

On routers without external storage (e.g. hAP ax2), download into a RAM disk and extract to internal storage. Replace `<owner>/<repo>` with the image built by your GitHub Actions workflow. The full image is about 12 MB, so the RAM disk has to be bigger than that:

```
/disk add type=tmpfs tmpfs-max-size=16M
/container/config set registry-url=https://ghcr.io tmpdir=tmp1/pull

/container add remote-image=<owner>/<repo>:latest interface=veth1 envlist=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=containers/tailscale mounts=tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

6b. Tar archive file

Using the file `tailscale.tar` generated by running `build.sh`, upload the file to your router. Below we  assume the image has been uploaded to the router as `disk1/tailscale.tar`

```
/container add file=disk1/tailscale.tar interface=veth1 envlist=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=disk1/containers/tailscale mounts=tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```
Note the **cmd** parameter is required for RouterOS 7.22+

If you want to see the container output in the router log add `logging=yes` to the container add command. 

6c. Tar archive file (routers without external storage)

For routers without USB port (tested on hAP ax2) it's possible to use ramdisk to temporary store `tailscale.tar` file.

Firstly make sure that there is no old version of container installed. Firstly create `tmpfs` disk:

```
/disk add type=tmpfs tmpfs-max-size=16M
```
Upload `tailscale.tar` file to `tmp1/` disk (or move it after uploading to root folder)

Then start container like in 6b:

```
/container add file=tmp1/tailscale.tar interface=veth1 envlist=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=containers/tailscale mounts=tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

Router will unpack tarball to internal storage. Once container is created it's ok to remove tarball from `tmpfs`. Also,
container will be preserved after router reboot.

### Start the Container

Ensure the container has been extracted and added using `/container/print`. The start the container using

```
/container/start 0
```

### Verify Connectivity

In the Tailscale console, check the router is authenticated and enable the subnet routes. Your tailscale hosts should now be able to reach the router's LAN subnet. 

The minimal image has no SSH server. Access the container via the router CLI:

```
/container/shell 0
mikrotik/# 
```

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

### Automatic updates

RouterOS doesn't update container images by itself, but a script run by the scheduler can. [tailscale-update.rsc](tailscale-update.rsc) asks GitHub once a day whether the repository the image comes from has a newer release than the container's image tag. If it has, the script sets the container's `remote-image` to the new version, and RouterOS 7.22 or newer stops the container, pulls the image and starts it again with the same settings. The script also:

* keeps the image variant: `1.106.7-full` becomes `1.106.8-full`, `-armv5` stays `-armv5`. A container on a `latest` tag is switched once to the matching version tag (`latest-full` to `1.106.8-full`), so `remote-image` shows what is installed and the container is only restarted when there is a new version,
* pulls the previous image again if the new version doesn't come up,
* starts the container if it is set to start on boot but isn't running, and pulls the image again if it is missing,
* deletes the `<root-dir>.backup` folders RouterOS leaves after a pull, which take as much flash as the container itself,
* doesn't pull when `/var/lib/tailscale` isn't a container mount (step 5), because Tailscale's identity and keys would be lost, or when there isn't enough free space.

It needs RouterOS 7.22 or newer and a container created from the registry (`remote-image`, step 6a): a container created from a `.tar` file can't be pulled again. Install it, replacing `<owner>/<repo>` with your repository:

```
/system/script/add name=tailscale-update source=([/tool/fetch url="https://raw.githubusercontent.com/<owner>/<repo>/main/tailscale-update.rsc" output=user as-value]->"data")
/system/scheduler/add name=tailscale-update start-time=07:47:00 interval=1d on-event="/system/script/run tailscale-update"
```

Run it once by hand to see what it does:

```
/system/script/run tailscale-update
/log/print where message~"tailscale-update"
```

* Updating restarts the container, so Tailscale is offline for about half a minute. The daily GitHub build starts at 04:17 UTC; 07:47 on the router leaves it time to finish (the router's clock must be right, e.g. with NTP).
* Put `no-auto-update` in a container's comment to leave that container alone.
* To get a newer version of the script later, run the first command again with `/system/script/set tailscale-update source=...` instead of `add name=tailscale-update`.
* The script only finds new versions while the GitHub workflow keeps making releases. GitHub turns off scheduled workflows after 60 days without activity in the repository (see Build with GitHub Actions).

### Via Update Command
Stop and then update the container.

```
/container/stop 0
/container/update 0
```

### Via Script
See the **upgrade.rsc** script. To use the script, edit the *hostname* variable to match your container
and import the script - note the script assumes the container repository is being used.

```
/system script add name=upgrade source=[ /file get upgrade.rsc contents];
```

Run the script:
```
/system script 
run [find name="upgrade"];

Stopping the container...
Waiting for the container to stop...
Waiting for the container to stop...
Waiting for the container to stop...
Stopped.
Removing the container...
Waiting for the container to be removed...
Removed.
Adding the container...
Waiting for the container to be added...
Waiting for the container to be added...
Waiting for the container to be added...
Waiting for the container to be added...
Waiting for the container to be added...
Waiting for the container to be added...
Added.
Starting the container.
```

Note the script will continue to run if you are connecting over the tailnet. When completed, check the router is authenticated and enable the subnet routes in the Tailscale console.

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
* the uploaded `tailscale.tar`: delete it once the container is created, or upload it to a RAM disk (step 6c),
* the download folder set with `/container/config tmpdir=` when pulling images; a RAM disk works there too,
* the full image keeps Tailscale's logs in `/var/lib/tailscale` until they are uploaded to Tailscale. That is normally small, but can grow to about 100 MB if uploading stops working. To turn off Tailscale's log uploading and this buffer, add `TS_NO_LOGS_NO_SUPPORT` with the value `true` to the container's environment; Tailscale support then can't see this node's logs.

## Contributing

We welcome suggestions and feedback from people interested in integrating Tailscale on the RouterOS platform. Please send a PR or create an issue if you're having any problems.

## License

This project is a fork of [Fluent-networks/tailscale-mikrotik](https://github.com/Fluent-networks/tailscale-mikrotik) and, like the original, is licensed under the BSD 3-Clause License (see [LICENSE](LICENSE)). It is not affiliated with or endorsed by Fluent Networks, Tailscale Inc. or MikroTik.

The container images also contain third-party software under its own licenses: Tailscale and its Go modules (BSD-3-Clause, MIT, Apache-2.0 and others), BusyBox and iptables (GPL-2.0), musl (MIT) and Dropbear (MIT). [NOTICE](NOTICE) lists them. Every image includes the license texts in `/usr/share/licenses`, and every GitHub release has the source code of BusyBox, iptables, musl and Dropbear attached.

