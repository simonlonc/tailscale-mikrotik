# Building

## With GitHub Actions

The workflow in [.github/workflows/build.yml](../.github/workflows/build.yml) builds the images on GitHub, so you don't need Docker. It runs:

* **daily**: if a new stable Tailscale version is out, it is built and published as a new GitHub release (e.g. `v1.106.8`) and the `latest` tags move to it. If there is nothing new, the run ends after a few seconds.
* on every push to `main` (rebuilds the current Tailscale version and refreshes that release's files; changes to only the documentation (`README.md`, `docs/`) or the `.rsc` router scripts don't start a build),
* manually from the **Actions** tab (**Build image** → **Run workflow**), where you can pick a Tailscale version and extra features. Runs with extra features build only one custom image with a tag like `:1.106.8-ssh-useexitnode`, don't move `latest` and don't make a release.

To run your own copy, fork this repository and enable Actions in the fork. The images then appear as `ghcr.io/<owner>/<repo>`: set the package visibility to **Public** in the package's settings on GitHub, so that routers can pull without credentials, and use `<owner>/<repo>` instead of `simonlonc/tailscale-mikrotik` in the commands of this documentation.

To get an email when a new release appears, use **Watch → Custom → Releases** on the repository. GitHub turns off scheduled workflows in public repositories after 60 days without activity; if that happens, re-enable the workflow in the **Actions** tab.

## Locally

`build.sh` uses [Docker Buildx](https://docs.docker.com/buildx/working-with-buildx/) and writes the image to **`tailscale.tar`**. Everything (Tailscale, busybox, iptables, musl, Dropbear) is downloaded and cross-compiled inside the build, so no local Go, Tailscale checkout or CPU emulation is needed.

```
./build.sh                                   # arm64, newest stable Tailscale
PLATFORM=linux/arm/v7 ./build.sh             # linux/arm64, linux/arm/v7, linux/arm/v5 or linux/amd64
TAILSCALE_VERSION=1.106.8 ./build.sh         # a specific Tailscale version
TS_ALL_FEATURES=true ./build.sh              # the full image
TS_EXTRA_FEATURES=ssh,useexitnode ./build.sh # the default image plus some features
```

The features of the default image are listed in `TS_FEATURES` in the [Dockerfile](../Dockerfile); `go run ./cmd/featuretags --list` in the Tailscale source lists all of them. Each added feature makes the image bigger.
