# Watchdog modem reset loop (2026-11-27)

## Symptom
In the store the network kept dropping and the router looked like it rebooted without
recovering.

## Evidence
- `logread` lives in RAM only (128 KB, no `log_file`), so it is lost on reboot.
- `/root/wan.log` survives: 15 `AT+CFUN=1,1` between 17:16 and 19:26, one every 3-4 min,
  about 2 min of downtime each. No router reboot.
- RSRQ -15 at the time, against -9..-14 in the 2026-11-05 measurements.

## Root cause
`wan-up.sh` acted on one lost ping to `1.1.1.1`. Its first step, `ifup wan`, tears down a
working QMI session. It waited a fixed 25 s; the bearer took longer, so every event ended in
a modem reset. No limit on resets.

## Fix
- Targets `1.1.1.1`, `8.8.8.8`, `9.9.9.9`, 2 pings each; act only on the 2nd failed cycle.
- Poll up to 60 s after `ifup`, up to 90 s after the modem reset.
- At most one `AT+CFUN=1,1` per 15 min (`/tmp/wan-up.last-reset`).
- `flock` on `/tmp/wan-up.lock`; the old file lock stayed behind after a `kill -9`.
- Log lines carry `up=` and the signal; `arranque` marks each boot; log cut at 64 KB.
- Previous script kept on the router at `/root/wan-up.sh.bak-20261127`.

## Verification (on the router)
- LTE up: exits in 1 s, no action.
- ICMP dropped by nft for one cycle: `ping falhou (1/2)` then `recuperou sozinho`, no ifup.
- `ifdown wan`: `inicio` at the 2nd cycle, `recuperado: ifup` 14 s later; 1m50s total.

## Naming: loja -> guest (2026-11-27)
- The router uses `guest` (anonymous firewall sections); the repo used `loja` (named).
- Repo aligned to `guest`: installer, `config/uci-export.txt`, README, NOTES. No change on
  the router.
- The installer deletes every firewall section whose name/src is `loja` or `guest`
  (`uci -X show`, real cfg ids, so anonymous indices do not shift), plus `network.loja`,
  `br-loja` and `dhcp.loja`. Dry-tested on the router with `uci revert`: 4 anonymous guest
  sections removed, 3 named ones created, no duplicates.
