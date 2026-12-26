# Routing and site-to-site VPN

This page explains how traffic gets between the LAN, the router, the container and the tailnet, how to give tailnet devices access to the router's networks, how to connect two sites, which firewall rules matter, and when port forwarding or UPnP helps. The examples use the network from [Router setup](setup.md): the LAN `192.168.88.0/24`, the container bridge `dockers` with `172.17.0.1` on the router and `172.17.0.2` in the container.

```
LAN device                router                         container                  tailnet
192.168.88.10  <------>   192.168.88.1 | 172.17.0.1  <--> 172.17.0.2 | tailscale0 <--> 100.x.y.z
                          (bridge, LAN)  (dockers)        (veth1)
```

## How traffic flows

**From the tailnet to the LAN.** A tailnet device sends traffic for `192.168.88.0/24` to the container, because the container advertises that route (`ADVERTISE_ROUTES`, approved in the Tailscale admin console). Tailscale on Windows, macOS, iOS and Android uses approved subnet routes by default; Linux devices need `--accept-routes`. The container forwards the traffic to the router, and the router to the LAN. By default Tailscale source-NATs this traffic (`--snat-subnet-routes=true`): LAN devices see it coming from the container's address `172.17.0.2`, so they need no route back.

**From the LAN to the tailnet.** The router sends traffic for `100.64.0.0/10` to the container (setup [step 4](setup.md#4-route-the-tailnet-through-the-container)), and the container sends it into the tailnet. The tailnet device sees the LAN device's own address, e.g. `192.168.88.10`, and needs a route back to it, which it has if it uses the router's subnet route (see above). If it doesn't, let the container masquerade this traffic ([below](#masquerade-lan-traffic-into-the-tailnet-optional)).

## Give tailnet devices access to the router's networks

Tailnet devices can reach the networks the container advertises in `ADVERTISE_ROUTES`, and nothing else behind the router. If you want tailnet devices to reach every address in one of the router's networks, advertise the whole network; to allow only some devices, advertise just their addresses. The router's networks are listed by:

```
/ip/address/print
```

| `ADVERTISE_ROUTES` | Tailnet devices can reach |
| --- | --- |
| `192.168.88.0/24` | every address on the LAN |
| `192.168.88.0/24,192.168.10.0/24` | the LAN and a VLAN |
| `192.168.88.10/32,192.168.88.20/32` | only these two devices, e.g. a NAS and a printer |

1. Set the networks and start the container again (give it a few seconds to stop first):

```
/container/envs/set [find list="tailscale" key="ADVERTISE_ROUTES"] value="192.168.88.0/24,192.168.10.0/24"
/container/stop 0
/container/start 0
```

2. Approve the routes in the Tailscale admin console (Machines → the router → Edit route settings), unless the tailnet policy [approves them automatically](#site-to-site-vpn).

3. Make sure the router passes the traffic on:

* The container sends traffic for each advertised network to the router (`CONTAINER_GATEWAY`), and the router delivers it like any other routed traffic.
* The route back: with Tailscale's default source NAT, the devices answer the container's address, which the router knows. With `--snat-subnet-routes=false`, or for traffic that devices on the LAN start themselves, they answer the tailnet device's own `100.x.y.z` address, so the router needs a route for the tailnet's addresses to the container. Setup [step 4](setup.md#4-route-the-tailnet-through-the-container) adds it; check with `/ip/route/print where dst-address=100.64.0.0/10`:

```
/ip/route/add dst-address=100.64.0.0/10 gateway=172.17.0.2 comment="tailscale: tailnet"
```

* MikroTik's default firewall lets traffic from the container into the LAN. If you separate networks with firewall rules, for example VLANs that can't reach each other, allow the container bridge into the advertised ones, above your drop rules (see [Firewall](#firewall)):

```
/ip/firewall/filter add chain=forward in-interface=dockers dst-address=192.168.10.0/24 action=accept comment="tailscale: tailnet to VLAN 10"
```

* The router's own addresses, such as `192.168.88.1`, are inside the advertised network, but traffic to the router itself is handled by the input chain, which drops it by default; see [Reaching the router from the tailnet](#firewall).

4. Optionally limit who gets what in the tailnet policy. For example, admins reach the whole LAN, and everyone else only file sharing on the NAS:

```
"grants": [
  {"src": ["autogroup:admin"], "dst": ["192.168.88.0/24"], "ip": ["*"]},
  {"src": ["autogroup:member"], "dst": ["192.168.88.10/32"], "ip": ["tcp:445"]},
],
```

## Masquerade LAN traffic into the tailnet (optional)

With this, tailnet devices see traffic from the LAN, and from the router itself, as coming from the router's Tailscale address, so they don't need a route back. Don't use it for a site-to-site connection, where each site should see the other's real addresses.

Create the script in the container's state folder (it is on the router as `tailscale/running.sh`, the mount from [step 5](setup.md#5-environment-variables-and-mount)):

```
/container/shell 0
echo 'iptables -t nat -A POSTROUTING -o tailscale0 -j MASQUERADE' > /var/lib/tailscale/running.sh
exit
```

Then run it every time Tailscale is up, and restart the container:

```
/container/envs add list="tailscale" key="RUNNING_SCRIPT" value="/var/lib/tailscale/running.sh"
/container/stop 0
/container/start 0
```

## Site-to-site VPN

Two (or more) routers, each running the container, connect their LANs through the tailnet. Devices at one site reach devices at the other site by their normal addresses, without Tailscale on them. See also Tailscale's [site-to-site networking](https://tailscale.com/kb/1214/site-to-site) guide.

| | Site A | Site B |
| --- | --- | --- |
| LAN | `192.168.88.0/24` | `192.168.89.0/24` |
| Router | `192.168.88.1` | `192.168.89.1` |
| Container | `172.17.0.2` | `172.17.0.2` |

The LANs must not overlap; if both sites use `192.168.88.0/24`, change one of them first. The container networks may be the same at both sites, because they are not advertised.

Set up both routers as in [Router setup](setup.md), then:

**1. Advertise the LAN, accept the other site's routes and turn off SNAT** (see [Tailscale options](options.md#routing)). `--accept-routes` makes the container send traffic for the other site into the tailnet and accept traffic coming from it. `--snat-subnet-routes=false` keeps the real source addresses, so devices at each site see the other site's addresses instead of the container's.

Site A:

```
/container/envs/set [find list="tailscale" key="ADVERTISE_ROUTES"] value="192.168.88.0/24"
/container/envs/set [find list="tailscale" key="TAILSCALE_ARGS"] value="--accept-routes --snat-subnet-routes=false"
/container/stop 0
/container/start 0
```

Site B:

```
/container/envs/set [find list="tailscale" key="ADVERTISE_ROUTES"] value="192.168.89.0/24"
/container/envs/set [find list="tailscale" key="TAILSCALE_ARGS"] value="--accept-routes --snat-subnet-routes=false"
/container/stop 0
/container/start 0
```

**2. Route the other site's LAN to the container.** The route for `100.64.0.0/10` from setup step 4 stays: without SNAT, replies to tailnet devices also have to go through the container.

Site A:

```
/ip/route/add dst-address=192.168.89.0/24 gateway=172.17.0.2 comment="tailscale: site B"
```

Site B:

```
/ip/route/add dst-address=192.168.88.0/24 gateway=172.17.0.2 comment="tailscale: site A"
```

**3. Approve the routes** of both routers in the Tailscale admin console (Machines → the router → Edit route settings).

**4. Lower the TCP MSS.** The tunnel's MTU is 1280 bytes, but devices on both LANs use 1500. Without this, large transfers between the sites can hang when ICMP "fragmentation needed" messages get lost. Tailscale's subnet router doesn't adjust the MSS itself, so the router does it (1280 minus 40 bytes of IP and TCP headers), on both routers:

```
/ip/firewall/mangle
add chain=forward out-interface=dockers protocol=tcp tcp-flags=syn tcp-mss=1241-65535 action=change-mss new-mss=1240 passthrough=yes comment="tailscale: MSS for the tunnel"
add chain=forward in-interface=dockers protocol=tcp tcp-flags=syn tcp-mss=1241-65535 action=change-mss new-mss=1240 passthrough=yes comment="tailscale: MSS for the tunnel"
```

**5. Allow the traffic in the tailnet policy.** The default policy allows everything. With your own policy, allow the sites to reach each other, for example:

```
"grants": [
  {"src": ["192.168.88.0/24"], "dst": ["192.168.89.0/24"], "ip": ["*"]},
  {"src": ["192.168.89.0/24"], "dst": ["192.168.88.0/24"], "ip": ["*"]},
],
```

If the routers are tagged (an auth key created with a tag, e.g. `tag:router`), the admin console can approve their routes automatically:

```
"autoApprovers": {
  "routes": {
    "192.168.88.0/24": ["tag:router"],
    "192.168.89.0/24": ["tag:router"],
  },
},
```

**Test** from a computer at site A: `ping 192.168.89.1`. `traceroute 192.168.89.1` (`tracert` on Windows) shows the way through router A and the two containers. In the container, `tailscale status` lists the other router and whether the connection is direct or relayed (see [Direct connections](#direct-connections-port-forwarding-and-upnp)).

A router can also be an exit node (`--advertise-exit-node` in `TAILSCALE_ARGS`). Together with `--snat-subnet-routes=false`, `tailscale up` prints a warning, because without SNAT the replies from the internet only come back if the network routes `100.64.0.0/10` to the container. The route from setup step 4 does that, and the router's masquerade rule for the internet (part of the default configuration) handles the address translation.

## Firewall

With MikroTik's default configuration, the setup works without new firewall rules:

* **Forward:** the default rules only drop new connections coming from the internet (`in-interface-list=WAN`). Traffic between the LAN and the `dockers` bridge, and from the container to the internet, is allowed.
* **NAT:** the default `masquerade` rule (`out-interface-list=WAN`) gives the container internet access. Traffic between the LAN, the container and the other site isn't translated.
* **Input:** the default rule `defconf: drop all not coming from LAN` drops traffic to the router itself from the container, and so from the whole tailnet.

**Reaching the router from the tailnet.** To manage the router over Tailscale (WinBox, SSH or WebFig at `192.168.88.1`), allow these services from the container bridge, above the rule that drops everything else:

```
/ip/firewall/filter add chain=input in-interface=dockers protocol=tcp dst-port=22,80,443,8291 action=accept comment="tailscale: manage the router from the tailnet" place-before=[find where comment="defconf: drop all not coming from LAN"]
```

If your firewall has no rule with that comment, leave out `place-before=...` and move the new rule above your own drop rule.

The simplest alternative, `/interface/list/member add interface=dockers list=LAN`, treats the container bridge like the LAN: every tailnet device your policy lets reach the router can then use all of the router's services, including its DNS. Limit who can reach the router in the tailnet policy either way.

**A stricter firewall.** If your forward chain ends with a rule that drops everything not explicitly allowed, add these above it:

```
/ip/firewall/filter
add chain=forward in-interface=dockers out-interface-list=LAN action=accept comment="tailscale: tailnet to LAN"
add chain=forward in-interface-list=LAN out-interface=dockers action=accept comment="tailscale: LAN to tailnet"
add chain=forward in-interface=dockers out-interface-list=WAN action=accept comment="tailscale: container to internet"
```

Without a masquerade rule for the internet, add one for the container:

```
/ip/firewall/nat add chain=srcnat src-address=172.17.0.0/16 out-interface-list=WAN action=masquerade comment="tailscale: container to internet"
```

## Direct connections, port forwarding and UPnP

Tailscale connects devices directly when it can, and otherwise relays the traffic through Tailscale's DERP servers, which works but is slower. Check it in the container:

```
/container/shell 0
tailscale status        # "direct" or "relay" for each peer with recent traffic
tailscale ping 100.x.y.z
tailscale netcheck
```

**Usually nothing is needed.** Tailscale's NAT traversal gets through the router's masquerade NAT, so most connections are direct without port forwarding or UPnP. If a connection stays relayed, the other side's network may be the hard one; it can also be your internet provider's NAT (CGNAT: the router's WAN address is from `100.64.0.0/10` or a private range). Then neither of the options below helps.

**Option 1: port forwarding** (both images). Give Tailscale a fixed UDP port and forward it to the container. If `TAILSCALED_ARGS` already exists, add `--port=41641` to its value instead.

```
/container/envs add list="tailscale" key="TAILSCALED_ARGS" value="--port=41641"
/ip/firewall/nat add chain=dstnat in-interface-list=WAN protocol=udp dst-port=41641 action=dst-nat to-addresses=172.17.0.2 to-ports=41641 comment="tailscale: direct connections"
/container/stop 0
/container/start 0
```

The default firewall lets forwarded (dst-nat) traffic in, so no filter rule is needed.

**Option 2: UPnP** (full image only). The default image has no UPnP/NAT-PMP client, so UPnP does nothing for it. With the full image, the router can open the port when Tailscale asks for it. Make only the container bridge an internal interface, so that devices on the LAN can't open ports:

```
/ip/upnp set enabled=yes
/ip/upnp/interfaces add interface=ether1 type=external
/ip/upnp/interfaces add interface=dockers type=internal
```

Port forwarding does the same job with less exposure, so prefer it when you can.
