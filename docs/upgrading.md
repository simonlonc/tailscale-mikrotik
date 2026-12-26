# Upgrading

There are two ways to get a new version: a script on the router updates the container automatically, or you pull the image again yourself. Both need RouterOS 7.22 or newer and a container created from the registry ([step 6a](setup.md#6a-from-the-registry)). Updating restarts the container, so Tailscale is offline for about half a minute. In the commands below, `0` is the container's number in `/container/print`.

## Option 1: automatic updates

[tailscale-update.rsc](../tailscale-update.rsc), run every day by the scheduler, asks GitHub whether the repository the image comes from has a newer release than the container's image tag. If it has, the script sets the container's `remote-image` to the new version, and RouterOS stops the container, pulls the image and starts it again with the same settings. The script also:

* keeps the image variant: `1.106.7-full` becomes `1.106.8-full`, `-armv5` stays `-armv5`. A container on a `latest` tag is switched once to the matching version tag (`latest-full` to `1.106.8-full`), so `remote-image` shows what is installed and the container is only restarted when there is a new version,
* pulls the previous image again if the new version doesn't come up,
* starts the container if it is set to start on boot but isn't running, and pulls the image again if it is missing,
* deletes the `<root-dir>.backup` folders RouterOS leaves after a pull, which take as much flash as the container itself,
* doesn't pull when `/var/lib/tailscale` isn't a container mount ([step 5](setup.md#5-environment-variables-and-mount)), because Tailscale's identity and keys would be lost, or when there isn't enough free space.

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
* The script finds new versions only while the GitHub workflow keeps making releases (see [Building](building.md)).

## Option 2: pull the image again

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

On RouterOS before 7.22, remove the container and add it again ([step 6](setup.md#6-create-the-container)).
