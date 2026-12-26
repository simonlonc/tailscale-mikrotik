# Troubleshooting

## Router storage keeps filling up

Older **full** images could update Tailscale by themselves: when auto-updates were turned on for the tailnet, or when someone used a device's update option in the Tailscale admin console. Such an update downloads Tailscale's official package into the container and replaces the image's small binaries with the official ones, around 60 MB, which can fill a router's flash. Current images can't do this: Tailscale knows it runs in a container, and the full image is built without the self-update feature. To update Tailscale, update the image (see [Upgrading](upgrading.md)).

To check a running container, open a shell with `/container/shell 0`:

```
ls -la /usr/local/bin       # tailscale should be a link to tailscaled
du -sh /tmp /usr/local/bin /var/lib/tailscale
```

If `tailscale` is a separate large file, or `tailscaled` is much bigger than in the image (about 4 MB default, 10 MB full), a self-update has replaced them. Remove the container, make sure its root-dir folder is gone from the router's files, and add it again from the current image.

Other things that take flash:

* `<root-dir>.backup` folders (e.g. `containers/tailscale.backup`): RouterOS keeps the previous files of a container there after `/container/repull` or a change of `remote-image`. They are not needed once the container runs; remove them with `/file/remove [find where name~"^containers/tailscale[.]backup"]` (use your root-dir). The [automatic update script](upgrading.md#option-1-automatic-updates) does this by itself,
* an uploaded `.tar` image file: delete it once the container is created, or upload it to a RAM disk ([step 6b](setup.md#6b-from-a-file)),
* the download folder set with `/container/config tmpdir=` when pulling images; a RAM disk works there too,
* the full image keeps Tailscale's logs in `/var/lib/tailscale` until they are uploaded to Tailscale. That is normally small, but can grow to about 100 MB if uploading stops working. To turn off Tailscale's log uploading and this buffer, add `TS_NO_LOGS_NO_SUPPORT` with the value `true` to the container's environment; Tailscale support then can't see this node's logs.
