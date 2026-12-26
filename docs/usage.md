# Using the container

## Shell

```
/container/shell 0
```

## Tailscale SSH (full image)

Add `--ssh` to `TAILSCALE_ARGS` ([step 5](setup.md#5-environment-variables-and-mount), [Tailscale options](options.md#access)). The tailnet policy decides who may connect. The container has only the `root` user, so the policy has to allow `root`; `autogroup:nonroot` doesn't match anything there. The default policy lets you connect to your own untagged devices (`autogroup:self`) after a check in the browser. For a tagged node (an auth key created with a tag, or `--advertise-tags=tag:router` in `TAILSCALE_ARGS`), add a rule, for example:

```
"tagOwners": {
  "tag:router": ["autogroup:admin"],
},
"ssh": [
  {"action": "accept", "src": ["autogroup:member"], "dst": ["tag:router"], "users": ["root"]},
],
```

Then connect from a device on the tailnet with `ssh root@mikrotik` (the container's host name). See [Tailscale SSH](https://tailscale.com/kb/1193/tailscale-ssh).

## SSH client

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

`~/.ssh` is stored in `/var/lib/tailscale/.ssh`, so with the `tailscale` mount from [step 5](setup.md#5-environment-variables-and-mount) your keys and known hosts survive container updates.
