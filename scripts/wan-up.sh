#!/bin/sh
LOG=/root/wan.log
LOG_MAX_BYTES=65536
FAILS_FILE=/tmp/wan-up.fails
LAST_RESET_FILE=/tmp/wan-up.last-reset
BOOT_MARK=/tmp/wan-up.booted
FAILS_TO_ACT=2
RESET_GAP=900
TARGETS="1.1.1.1 8.8.8.8 9.9.9.9"

uptime_s() {
  cut -d. -f1 /proc/uptime
}

say() {
  echo "$(date "+%F %T") up=$(uptime_s)s $*" >> "$LOG"
}

uq() {
  out=/tmp/uq.$$
  rm -f "$out"
  ( uqmi -d /dev/cdc-wdm0 "$@" > "$out" 2>&1 ) &
  pid=$!
  i=0
  while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 12 ]; do
    sleep 1
    i=$((i + 1))
  done
  kill -9 "$pid" 2>/dev/null
  cat "$out"
  rm -f "$out"
}

signal() {
  uq --get-signal-info | tr -d ' \t\n"{}'
}

net_ok() {
  for target in $TARGETS; do
    if ping -c2 -W3 -I wwan0 "$target" >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

wait_net() {
  deadline=$(( $(uptime_s) + $1 ))
  while [ "$(uptime_s)" -lt "$deadline" ]; do
    if net_ok; then
      return 0
    fi
    sleep 5
  done
  return 1
}

restart_wan() {
  killall -q uqmi
  uq --sync >/dev/null
  ( ifup wan >/dev/null 2>&1 & )
}

trim_log() {
  [ -f "$LOG" ] || return 0
  [ "$(wc -c < "$LOG")" -gt "$LOG_MAX_BYTES" ] || return 0
  tail -n 400 "$LOG" > "$LOG.tmp"
  mv "$LOG.tmp" "$LOG"
}

reset_allowed() {
  [ -f "$LAST_RESET_FILE" ] || return 0
  since=$(( $(uptime_s) - $(cat "$LAST_RESET_FILE") ))
  [ "$since" -ge "$RESET_GAP" ]
}

reset_modem() {
  uptime_s > "$LAST_RESET_FILE"
  say "registado sem dados -> AT+CFUN=1,1 [$(signal)]"
  printf "AT+CFUN=1,1\r" > /dev/ttyUSB2 2>/dev/null
  sleep 60
  restart_wan
  if wait_net 90; then
    say "recuperado: reset do modem [$(signal)]"
    return 0
  fi
  say "continua em baixo [$(signal)]"
}

recover() {
  say "inicio: rede em baixo ha $FAILS_TO_ACT ciclos [$(signal)]"
  restart_wan
  if wait_net 60; then
    say "recuperado: ifup [$(signal)]"
    return 0
  fi
  reg=$(uq --get-serving-system | grep -c '"registration": "registered"')
  if [ "$reg" = "0" ]; then
    say "sem registo (SIM/cobertura) - retry no proximo ciclo [$(signal)]"
    return 0
  fi
  if ! reset_allowed; then
    say "reset adiado: ultimo ha menos de ${RESET_GAP}s [$(signal)]"
    return 0
  fi
  reset_modem
}

exec 9> /tmp/wan-up.lock
flock -n 9 || exit 0
[ "$(uptime_s)" -lt 150 ] && exit 0

if [ ! -e "$BOOT_MARK" ]; then
  touch "$BOOT_MARK"
  trim_log
  say "arranque"
fi

if net_ok; then
  if [ -s "$FAILS_FILE" ]; then
    say "falha isolada, recuperou sozinho [$(signal)]"
  fi
  rm -f "$FAILS_FILE"
  exit 0
fi

fails=$(( $(cat "$FAILS_FILE" 2>/dev/null || echo 0) + 1 ))
echo "$fails" > "$FAILS_FILE"
if [ "$fails" -lt "$FAILS_TO_ACT" ]; then
  say "ping falhou ($fails/$FAILS_TO_ACT) [$(signal)]"
  exit 0
fi

rm -f "$FAILS_FILE"
recover
