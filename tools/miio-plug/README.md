# miio-plug

Minimal **local miIO** client for `chuangmi.plug.m3`, used on the AP that hosts the
plug's Wi-Fi to power-cycle **AP8220-P3** when it hangs.

- UDP 54321; miIO hello + MD5 checksum + AES-128-CBC (byte-identical to python-miio).
- Commands: `info`, `get`, `on`, `off`, `cycle [sec]`, `raw <method> [params]`.
- No Python on the AP; only `libcrypto` (OpenSSL 3) is required.

## Config

`/etc/miio-plug.conf` (mode 0600):

```text
IP=<plug ip>
TOKEN=<32 hex>
SRC=<iot bridge ip>   # optional source bind
PORT=54321
TIMEOUT=5
```

## Build (OpenWrt musl aarch64)

```sh
CC=<libwrt-807x>/staging_dir/toolchain-aarch64_cortex-a53_gcc-14.3.0_musl/bin/aarch64-openwrt-linux-musl-gcc
SR=<libwrt-807x>/staging_dir/target-aarch64_cortex-a53_musl
$CC -O2 -o miio-plug miio-plug.c -I$SR/usr/include -L$SR/usr/lib -lcrypto
```

Requires `libcrypto.so.3` and `libgcc_s.so.1` on the target (present on the XR1710G AP).

## Deploy

```sh
scp miio-plug       root@<ap>:/usr/bin/miio-plug
scp p3-selfheal.sh  root@<ap>:/usr/bin/p3-selfheal
ssh root@<ap> 'chmod 755 /usr/bin/miio-plug /usr/bin/p3-selfheal'
```

## LuCI custom commands

`luci-app-commands` stores entries in `/etc/config/luci` as `config command`:

```text
plug-info   -> /usr/bin/miio-plug info
plug-off    -> /usr/bin/miio-plug off
plug-on     -> /usr/bin/miio-plug on
plug-cycle  -> /usr/bin/miio-plug cycle 45
```

## Self-heal

Local-only values live in `/etc/p3-selfheal.conf` (not in the repo), e.g.:

```text
TARGET=<p3 management ip>
```

`p3-selfheal probe` is read-only (HTTP LuCI :80, ~2 ms); `p3-selfheal check`
performs the actual cycle. The current deployment runs `probe` in cron pending
the audit fixes (persistent `pending_on` + upgrade interlock).

After `FAILS` consecutive failures, with cooldown/window limits, `check` runs
`off`, waits `OFF_SEC`, then `on` (3 retries). A `flock` guard prevents
overlapping cron runs during the off + retries.

Defaults: `FAILS=5` (~5 min at 1/min), `OFF_SEC=45` with `+5s` per repeat in the
same outage (cap 90s), `COOLDOWN=1800`, `MAX_RUNS=3` per `WINDOW=3600`.
Actions are logged as `ACTION=...` via `logger -t p3-selfheal` (syslog → Graylog).

Before `sysupgrade`, run `p3-selfheal pause` (and `resume` afterwards). `pause`
now waits for the cycle lock, confirms the relay is on, and persists/readbacks
the maintenance flag; it exits non-zero if it cannot guarantee that. `run` also
honors the flag. Any `off` persists `pending_on` and is cleared only by `get=on`;
on controller reboot, check/run complete `on` first and never send a new `off`.
The `ps` sysupgrade check remains best-effort; `pause` is the authoritative interlock.

Enable only after the plug token is confirmed:

```sh
echo '* * * * * /usr/bin/p3-selfheal check' >> /etc/crontabs/root
/etc/init.d/cron restart
```

Manual test: `/usr/bin/p3-selfheal run`.

## Token archive (all account devices)

`mijia_qr_dump.py` logs in via QR (or the saved session) and writes the whole
cloud device list with tokens to JSON/TXT:

```sh
/tmp/miio-venv/bin/python mijia_qr_dump.py --out-dir <icloud-dir>
```

The login session is cached in `~/.config/mijia-session.json` (0600), so later
runs skip the QR scan while the token is still valid.

## Security

- The device token is a secret. Keep it only in `/etc/miio-plug.conf` (0600) or an
  env/file outside the repository.
- The device token is for **local** miIO only; the cloud API needs a Mi account login.
- `miio-plug -v` no longer dumps the token on checksum failure (only got/calc).
