# NUT driver watchdog (optional, macOS)

A small, optional root LaunchDaemon that restarts a stuck NUT driver. It is
separate from UPS Menu Bar: the app itself never changes NUT or driver services.

## Problem it solves

After a Mac reboot or a power event, a NUT USB driver (for example `nutdrv_qx`)
can keep running while it no longer talks to the UPS. `upsd` then answers
`Data stale`, and UPS Menu Bar correctly shows stale data, until someone restarts
the driver by hand with `sudo launchctl kickstart -k system/<driver label>`.

## What it does

Once a minute the watchdog runs `upsc <UPS> ups.status`:

- **Success** — nothing happens; the failure counter is reset.
- **`Data stale` or `Driver not connected`** — counted. After 2 consecutive bad
  checks (`-n`) it runs `launchctl kickstart -k system/<driver label>`, at most
  once per 300 s (`-m`), so a UPS that is really disconnected is not restarted
  in a tight loop.
- **Any other error** (for example `upsd` not running, wrong UPS name) — only
  logged. Restarting the driver cannot fix it.

Events go to the unified log (tag `nut-driver-watchdog`) and to
`/var/log/nut-driver-watchdog.log`. Healthy checks write nothing.

## Requirements

- NUT is already installed and the driver runs as a **system** launchd service
  (a LaunchDaemon in `/Library/LaunchDaemons`). Find its label with
  `ls /Library/LaunchDaemons` or `sudo launchctl list | grep -i -E 'nut|ups'`.
- The UPS name as `upsd` serves it (`upsc -l`), e.g. `myups@localhost`.
- Administrator rights to install a LaunchDaemon.

## Install

Replace `myups@localhost` and `org.example.nut-driver` with your values.

```bash
cd tools/nut-driver-watchdog
sudo install -d /usr/local/libexec
sudo install -m 755 nut-driver-watchdog.sh /usr/local/libexec/nut-driver-watchdog.sh

sed -e 's|__UPS__|myups@localhost|' \
    -e 's|__DRIVER_LABEL__|org.example.nut-driver|' \
    local.ups.nut-driver-watchdog.plist.in > /tmp/local.ups.nut-driver-watchdog.plist
plutil -lint /tmp/local.ups.nut-driver-watchdog.plist
sudo install -m 644 -o root -g wheel /tmp/local.ups.nut-driver-watchdog.plist \
    /Library/LaunchDaemons/local.ups.nut-driver-watchdog.plist
sudo launchctl bootstrap system /Library/LaunchDaemons/local.ups.nut-driver-watchdog.plist
```

Check it once by hand (prints nothing while the UPS is healthy):

```bash
sudo /bin/sh /usr/local/libexec/nut-driver-watchdog.sh -u myups@localhost -l org.example.nut-driver
sudo launchctl print system/local.ups.nut-driver-watchdog | head -20
```

## Watch and remove

```bash
tail -f /var/log/nut-driver-watchdog.log
log show --last 1d --predicate 'eventMessage CONTAINS "nut-driver-watchdog"'

sudo launchctl bootout system/local.ups.nut-driver-watchdog
sudo rm /Library/LaunchDaemons/local.ups.nut-driver-watchdog.plist \
        /usr/local/libexec/nut-driver-watchdog.sh
sudo rm -r /var/db/nut-driver-watchdog
```

## Options

| Option | Default | Meaning |
|---|---|---|
| `-u` | — (required) | UPS identifier for `upsc` |
| `-l` | — (required) | launchd label of the driver (system domain) |
| `-c` | first of `/opt/homebrew/bin/upsc`, `/opt/homebrew/opt/nut/bin/upsc`, `/usr/local/bin/upsc`, `/opt/local/bin/upsc` | `upsc` path |
| `-n` | `2` | consecutive bad checks before restart |
| `-m` | `300` | minimum seconds between restarts |
| `-s` | `/var/db/nut-driver-watchdog` | state directory |

## Tests

`sh tools/nut-driver-watchdog/test_watchdog.sh` runs offline with fake `upsc`
and `launchctl`; it does not touch NUT or launchd.
