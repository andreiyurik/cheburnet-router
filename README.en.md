<div align="center">

<img src="assets/cheburashka.png" alt="cheburnet-router" width="160">

# cheburnet-router

### Automatic split tunneling for your whole home: chosen sites go direct, everything else through the VPN.

Set up an OpenWrt router once — every device on the Wi-Fi is covered: phones, laptops, smart TVs,
consoles. No app to install per device. The router decides per request: domains on **your** direct
list take the plain route (full speed, real IP — banks and local services keep working), all other
traffic goes into an encrypted AmneziaWG or VLESS tunnel. Several servers can be saved and switched in the
web panel without reinstalling.

[![OpenWrt](https://img.shields.io/badge/OpenWrt-25.12%2B-blue?logo=openwrt)](https://openwrt.org/)
[![License](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

<a href="assets/web-mgmt.png"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/web-mgmt-dark.png">
  <img src="assets/web-mgmt.png" alt="Web panel" width="320">
</picture></a>

</div>

> **Full documentation is in Russian** — see [README.md](README.md) and [`docs/`](docs/).
> This page is a summary for English-speaking visitors.

## Why it might interest you

- **Split tunneling driven by DNS, not by an app.** `dnsmasq-nftset` drops resolved IPs of your
  direct-list domains into an nftables set, nftables marks the packets, policy routing sends them
  out through the WAN. Everything else defaults to the tunnel — a list miss leaks *into* the VPN,
  never out.
- **No resident proxy on the fast path.** With AmneziaWG the data plane is pure kernel: dnsmasq + nftables +
  `ip rule` + AmneziaWG. Runs on a 128 MB RAM router; throughput is not bound by a userspace hop.
- **Two protocols.** AmneziaWG runs in the kernel and is the default. VLESS (via Xray, by link or
  subscription) is an option for networks where UDP does not work; Xray only carries the traffic,
  routing stays in the kernel ([ADR 0011](docs/kb/decisions/0011-vless-xray.md)).
- **Several servers with failover.** Save AmneziaWG and VLESS servers side by side, switch in one
  click, or let the watchdog move to a working one and come back when the first recovers.
- **Any uplink.** Cable, another Wi-Fi network, or a phone over USB.
- **Engine written in [ucode](https://github.com/jow-/ucode)**, not shell or Python: real types and
  exceptions, native uci/ubus bindings, zero runtime footprint, architecture-independent package
  (`PKGARCH:=all`). Setup wizard is Svelte talking to the router over ubus RPC.
- **Encrypted DNS (DoH), network-wide ad/tracker filtering, family filter, kill-switch** — all
  configured by the browser wizard, no config files to hand-edit.

## Installation

Requires a router running OpenWrt 25.12+ (≥128 MB RAM, ≥16 MB free flash) and an AmneziaWG `.conf`
or a VLESS link from your own VPS or any compatible provider.

```sh
ssh-keygen -R 192.168.1.1; ssh root@192.168.1.1
```
```sh
apk update && apk add curl
curl -fLo /tmp/cheburnet.sh https://raw.githubusercontent.com/andreiyurik/cheburnet-router/master/bootstrap/bootstrap.sh
sh /tmp/cheburnet.sh
```

The installer prints a one-time link to the web wizard at `http://192.168.1.1/cheburnet/?token=…`.
Upload the `.conf`, set passwords and Wi-Fi, press Install. Failed steps roll back automatically.

## Design notes

The project is educational first: no black boxes, only standard primitives you can inspect with
`nft list ruleset` and `ip rule show`. That is also why sing-box was rejected as the default
data plane — see [ADR 0001](docs/kb/decisions/0001-why-not-singbox.md) (Russian) and the
[architecture document](docs/architecture.md).

Contributions welcome — [CONTRIBUTING.md](CONTRIBUTING.md). Security reports —
[SECURITY.md](SECURITY.md). Questions and problems — please
[open an issue](https://github.com/andreiyurik/cheburnet-router/issues/new/choose) (preferred: the
answer stays where the next person will find it), or write to
[Telegram @andrei_yurik](https://t.me/andrei_yurik).

[MIT License](LICENSE)
