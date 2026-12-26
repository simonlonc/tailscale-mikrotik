# Tailscale options

The container starts Tailscale with:

```
tailscale up --reset --authkey="$AUTH_KEY" --login-server "$LOGIN_SERVER" --advertise-routes="$ADVERTISE_ROUTES" $TAILSCALE_ARGS
```

and `tailscaled` with `$TAILSCALED_ARGS`. The environment variables are set in [step 5](setup.md#5-environment-variables-and-mount) of the setup. This page lists the options that are useful on a router.

* `--authkey`, `--login-server` and `--advertise-routes` come from `AUTH_KEY`, `LOGIN_SERVER` and `ADVERTISE_ROUTES`; don't put them in `TAILSCALE_ARGS`.
* Because of `--reset`, every option that isn't in `TAILSCALE_ARGS` goes back to its default when the container starts. A setting changed in the container's shell with `tailscale set` is lost at the next start, so put lasting settings in `TAILSCALE_ARGS`.
* If `tailscale up` rejects an option, the container keeps retrying and Tailscale doesn't come up. Add `logging=yes` to the container to see the error in the router log.

To change the options, set the variable and start the container again (give it a few seconds to stop first):

```
/container/envs/set [find list="tailscale" key="TAILSCALE_ARGS"] value="--accept-routes --advertise-exit-node"
/container/stop 0
/container/start 0
```

## Options for `tailscale up` (`TAILSCALE_ARGS`)

### Routing

**`--accept-routes`**: use the subnet routes that other Tailscale nodes advertise. With it, the container sends traffic for other sites' networks into the tailnet and accepts traffic coming from them. Needed for [site-to-site](routing.md#site-to-site-vpn) connections and to reach networks behind other subnet routers. Off by default on Linux.

**`--snat-subnet-routes=false`**: by default Tailscale replaces the source address of traffic from the tailnet to your LAN with the container's address, so LAN devices need no route back. With `false`, LAN devices see the real addresses (`100.x.y.z` or the other site's addresses), which is what [site-to-site](routing.md#site-to-site-vpn) connections need; the router then has to route `100.64.0.0/10` (setup [step 4](setup.md#4-route-the-tailnet-through-the-container)) and the other sites' networks to the container.

**`--advertise-exit-node`**: offer the router as an exit node, so tailnet devices can send all their internet traffic through your router's internet connection. Approve it in the admin console (Machines → the router → Edit route settings → Use as exit node).

**`--exit-node=<ip or name>`** (full image only): send the container's own internet traffic through another tailnet device. Add **`--exit-node-allow-lan-access`** to keep the local networks reachable directly. This doesn't send your LAN's internet traffic through the exit node; that would need policy routing on the router. A router can't use an exit node and offer one (`--advertise-exit-node`) at the same time. In the default image this option makes `tailscale up` fail, because using an exit node isn't built in.

### Name and tags

**`--hostname=<name>`**: the router's name in the tailnet and in MagicDNS, e.g. `--hostname=router-home`. Without it, the container's `hostname` (from `/container/add`) is used.

**`--advertise-tags=tag:<name>`**: register the router as a tagged device, e.g. `--advertise-tags=tag:router`. A tagged device belongs to the tailnet instead of the user whose key added it, Tailscale turns off key expiry for it by default, and the tailnet policy can use the tag in rules (Tailscale SSH, [route auto-approval](routing.md#site-to-site-vpn)). The tag must be listed in `tagOwners` in the policy, and the auth key must be allowed to use it. Required when `AUTH_KEY` is an OAuth client secret (see below).

### Access

**`--ssh`** (full image only): run Tailscale SSH, so you can `ssh root@<hostname>` into the container from the tailnet, as allowed by the tailnet policy. See [Tailscale SSH](usage.md#tailscale-ssh-full-image). In the default image it is accepted but does nothing.

### DNS

**`--accept-dns=false`**: by default the container uses MagicDNS (Tailscale's DNS at `100.100.100.100`), so tailnet names resolve inside the container. With `false`, the container keeps the DNS servers from its `dns=` setting. This only affects the container itself, not the LAN.

### Firewall

**`--netfilter-mode=<on|nodivert|off>`**: how Tailscale manages iptables inside the container. The default `on` adds the rules for forwarding and for source NAT of subnet routes. `nodivert` creates Tailscale's rule chains but doesn't hook them in, for your own rules; `off` adds no rules, which also turns off source NAT. Keep the default unless you know you need something else.

## Options for `tailscaled` (`TAILSCALED_ARGS`)

**`--port=41641`**: use a fixed UDP port for connections between Tailscale devices instead of a random one. Needed for [port forwarding](routing.md#direct-connections-port-forwarding-and-upnp).

**`--no-logs-no-support`**: don't send Tailscale's logs to Tailscale, the same as `TS_NO_LOGS_NO_SUPPORT=true`. Tailscale support then can't see this node's logs. Only the full image sends logs.

**`--verbose=1`**: more detailed log messages, for troubleshooting together with `logging=yes`.

## `AUTH_KEY`

* A normal **auth key** from the admin console (Settings → Keys) is used once, when the router joins the tailnet; afterwards the node's state in the `tailscale` mount keeps it logged in. Create it as non-ephemeral, so the router isn't removed from the tailnet while it is offline. To tag the router, select the tag when creating the key.
* An **OAuth client secret** (`tskey-client-...`) creates a new auth key whenever the router needs to log in. It needs `--advertise-tags` in `TAILSCALE_ARGS`, and the devices it creates are ephemeral and not pre-approved unless you add options to the secret: `tskey-client-xxxx?ephemeral=false&preauthorized=true`.

## Examples

Subnet router for the LAN and exit node:

```
--accept-routes --advertise-exit-node
```

[Site-to-site](routing.md#site-to-site-vpn) connection:

```
--accept-routes --snat-subnet-routes=false
```

Tagged router with its own name and Tailscale SSH (full image):

```
--hostname=router-home --advertise-tags=tag:router --ssh --accept-routes
```

All Tailscale options are listed in Tailscale's [CLI reference](https://tailscale.com/kb/1080/cli).
