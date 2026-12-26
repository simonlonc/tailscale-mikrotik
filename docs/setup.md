# Router setup

These steps set up a router so that devices on your tailnet can reach the router's LAN.

## Requirements

* RouterOS 7 with the container package. RouterOS 7.22 or newer is recommended: the [automatic updates](upgrading.md#option-1-automatic-updates) need it, and the commands below use the property names of current RouterOS versions. If your RouterOS doesn't accept `envlists=`, `mountlists=` or `list=` (older versions), use `envlist=`, `mounts=` and `name=` instead.
* Storage: the default image fits the internal flash of routers like the hAP ax², the full image needs about 12 MB (see [Images](images.md)). When pulling, the image is downloaded to `tmpdir`, which can be a RAM disk (step 6).

Read MikroTik's [container documentation](https://manual.mikrotik.com/docs/containers/) for the disclaimer and security risks.

## Example network

* 192.168.88.0/24: the default bridge with the LAN ports, routed to the tailnet
* 172.17.0.0/16: a bridge with a virtual ethernet (veth) interface for the container

The WAN interface is **ether1**, as in the default configuration.

## 1. Enable container mode

Within 5 minutes after the command, confirm it by pressing the reset or mode button, or by turning the power off. Afterwards `/system/device-mode/print` shows `container: yes`.

```
/system/device-mode/update container=yes
```

## 2. Create a veth interface

```
/interface/veth add name=veth1 address=172.17.0.2/16 gateway=172.17.0.1
```

## 3. Create a bridge

Create a bridge for the container and add veth1 to it.

```
/interface/bridge add name=dockers
/ip/address add address=172.17.0.1/16 interface=dockers
/interface/bridge/port add bridge=dockers interface=veth1
```

## 4. Route the tailnet through the container

Route the tailnet's addresses from the LAN to the container. [Routing and site-to-site VPN](routing.md) explains the traffic flow, the firewall and connecting two sites.

```
/ip/route/add dst-address=100.64.0.0/10 gateway=172.17.0.2
```

## 5. Environment variables and mount

| Variable          | Description                                   | Comment                                      |
| ----------------- | --------------------------------------------- | -------------------------------------------- |
| AUTH_KEY          | Tailscale auth key, [OAuth client secret](https://tailscale.com/kb/1215/oauth-clients#registering-new-nodes-using-oauth-credentials) or Headscale pre-authenticated key | Generate it in the Tailscale console or with the Headscale CLI |
| ADVERTISE_ROUTES  | Comma-separated list of routes to advertise   |                                              |
| CONTAINER_GATEWAY | The container bridge (veth1) IP address on the router |                                      |
| LOGIN_SERVER      | Headscale login server                        | Only for a Headscale control server. Don't set it when using Tailscale |
| TAILSCALE_ARGS    | Additional arguments for `tailscale up`       | Optional. `--accept-routes` is needed to use the routes advertised by other subnet routers, `--netfilter-mode` controls how much iptables configuration Tailscale does, `--ssh` turns on [Tailscale SSH](usage.md#tailscale-ssh-full-image) (full image). See [tailscale up](https://tailscale.com/kb/1241/tailscale-up). |
| TAILSCALED_ARGS   | Additional arguments for `tailscaled`         | Optional                                     |
| STARTUP_SCRIPT    | Script to run in the container before tailscaled starts | Optional                         |
| RUNNING_SCRIPT    | Script to run in the container after tailscaled is running | Optional                      |
| TS_NO_LOGS_NO_SUPPORT | `true` turns off sending Tailscale's logs to Tailscale | Optional, full image. See [Troubleshooting](troubleshooting.md) |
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

## 6. Create the container

Create it from the registry (recommended, needed for [automatic updates](upgrading.md#option-1-automatic-updates)) or from a file.

The `cmd` parameter is required on RouterOS 7.22 and newer. To see the container's output in the router log, add `logging=yes`.

### 6a. From the registry

On routers without external storage, such as the hAP ax², download into a RAM disk and extract to internal storage. The full image is about 12 MB, so the RAM disk must be bigger than that:

```
/disk add type=tmpfs tmpfs-max-size=16M
/container/config set registry-url=https://ghcr.io tmpdir=tmp1/pull

/container/add remote-image=simonlonc/tailscale-mikrotik:latest interface=veth1 envlists=tailscale mountlists=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=containers/tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

For the full image use `:latest-full`, on an ARMv5 router `:latest-armv5` or `:latest-full-armv5` (see [Images](images.md)). With a USB stick, use e.g. `tmpdir=disk1/pull` and `root-dir=disk1/containers/tailscale` instead. Current RouterOS also accepts the registry in the image name (`remote-image=ghcr.io/simonlonc/tailscale-mikrotik:latest`), so `registry-url` can stay as it is, for example when other containers come from Docker Hub.

### 6b. From a file

Download the `.tar` file for your router from the [latest release](https://github.com/simonlonc/tailscale-mikrotik/releases/latest) (or build it, see [Building](building.md)), and upload it to the router. On routers without external storage, upload it to a RAM disk (`/disk add type=tmpfs tmpfs-max-size=16M`, then upload to `tmp1/`):

```
/container/add file=tmp1/tailscale-arm64.tar interface=veth1 envlists=tailscale mountlists=tailscale cmd=/usr/local/bin/tailscale.sh root-dir=containers/tailscale start-on-boot=yes hostname=mikrotik dns=8.8.4.4,8.8.8.8
```

RouterOS extracts the file to `root-dir`; delete the `.tar` file afterwards. A container created from a file can't be updated automatically.

## 7. Start the container

Start it once `/container/print` shows it extracted:

```
/container/start 0
```

In the Tailscale console, check that the router is connected and approve its subnet routes (and exit node). Devices on your tailnet can now reach the router's LAN.

Next: [Using the container](usage.md) · [Routing and site-to-site VPN](routing.md) · [Upgrading](upgrading.md)
