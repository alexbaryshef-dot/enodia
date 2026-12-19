#!/bin/sh
# transport-meow.sh — VLESS-несущая Enodia через meow-rs (SOCKS5 + hev/xtun).
#
# Contract matches transport-hy2.sh/xray-transport.sh:
#   up|down|cold|status|health|failover|dns|selection-release|endpoint
#   slot-up <id> <cfg>|slot-down <id>|slot-health <id>|slot-iface <id>
#
# The common marking (mark-core.sh, iptables/ipset, ip rule fwmark 0x1 -> table
# 1000, awg0) is NOT touched here.  meow owns only a local SOCKS5 listener on
# 127.0.0.1:10808 (slot port 10830+id); hev turns it into xtun.  No tun,
# tproxy-port, redir-port or routing-mark is present in the meow config, so
# meow installs no firewall rules of its own.
#
# Config plane: the VLESS profiles stay in Enodia's existing xray-configs/*.json
# store (produced by panel.js / subs-import.sh and selected by the existing
# xray selection journal).  At start they are converted to /tmp/enodia-meow*.yaml
# by meow-convert.sh.  The source profile is validated as simple VLESS; full
# Xray routing/balancer profiles are refused, not silently degraded.

ENODIA_DIR=${ENODIA_DIR:-/data/usr/app/enodia}
ENODIA_BIN=${ENODIA_BIN:-/data/usr/app/enodia-bin}
ENODIA_STATE=${ENODIA_STATE:-/data/usr/app/enodia-state}

if [ -f "$ENODIA_DIR/ct-lib.sh" ]; then . "$ENODIA_DIR/ct-lib.sh"; fi
if [ -f "$ENODIA_DIR/ipt-lib.sh" ]; then . "$ENODIA_DIR/ipt-lib.sh"; fi
if [ -f "$ENODIA_DIR/store-lib.sh" ]; then . "$ENODIA_DIR/store-lib.sh"; fi
if [ -f "$ENODIA_DIR/daemon-lib.sh" ]; then . "$ENODIA_DIR/daemon-lib.sh"; fi

command -v ipt_top >/dev/null 2>&1 || ipt_top() { _itc=$1; shift; iptables -C "$_itc" "$@" 2>/dev/null || iptables -I "$_itc" 1 "$@"; }
command -v ct_flush >/dev/null 2>&1 || ct_flush() { conntrack -F >/dev/null 2>&1 || true; }
command -v ct_flush_slot >/dev/null 2>&1 || ct_flush_slot() { :; }
command -v ct_flush_route >/dev/null 2>&1 || ct_flush_route() { ct_flush; }
command -v bin_path >/dev/null 2>&1 || bin_path() { printf '%s' "$ENODIA_BIN/$1"; }
command -v daemon_exec_nofile >/dev/null 2>&1 || daemon_exec_nofile() { "$@"; }
command -v daemon_log_fresh >/dev/null 2>&1 || daemon_log_fresh() { : > "$1" 2>/dev/null || true; }
command -v daemon_wait_port >/dev/null 2>&1 || daemon_wait_port() {
    DAEMON_WAIT_WHY=''; _dwi=0; while [ "$_dwi" -lt "$3" ]; do netstat -ltn 2>/dev/null | grep -q "$4:$5 " && return 0; sleep 1; _dwi=$((_dwi+1)); done
    netstat -ltn 2>/dev/null | grep -q "$4:$5 " && return 0
    DAEMON_WAIT_WHY="не появился за $3 с"; return 1; }
command -v daemon_wait_dev >/dev/null 2>&1 || daemon_wait_dev() {
    DAEMON_WAIT_WHY=''; _dwi=0; while [ "$_dwi" -lt "$3" ]; do ip link show "$4" >/dev/null 2>&1 && return 0; sleep 1; _dwi=$((_dwi+1)); done
    ip link show "$4" >/dev/null 2>&1 && return 0
    DAEMON_WAIT_WHY="не появился за $3 с"; return 1; }
command -v carrier_barred >/dev/null 2>&1 || carrier_barred() { return 1; }
command -v carrier_run >/dev/null 2>&1 || carrier_run() { case "$1" in -l) return 4 ;; -s) shift 2 ;; esac; shift; "$@"; }
command -v carrier_up_mark >/dev/null 2>&1 || carrier_up_mark() { return 0; }

if [ -f "$ENODIA_DIR/dns-lib.sh" ]; then . "$ENODIA_DIR/dns-lib.sh"; else
    echo "[meow-transport] нет $ENODIA_DIR/dns-lib.sh — обновите установку" >&2; exit 1
fi
if [ -f "$ENODIA_DIR/ip-lib.sh" ]; then . "$ENODIA_DIR/ip-lib.sh"; fi
if [ -f "$ENODIA_DIR/doh-lib.sh" ]; then . "$ENODIA_DIR/doh-lib.sh"; fi
command -v doh_apply_dns >/dev/null 2>&1 || doh_apply_dns() { return 1; }
command -v dns_upstream_put >/dev/null 2>&1 || dns_upstream_put() { mkdir -p /etc/dnsmasq.d; { echo no-resolv; for _dus in "$@"; do echo "server=$_dus"; done; } > /etc/dnsmasq.d/00-upstream.conf; /etc/init.d/dnsmasq restart >/dev/null 2>&1 || killall -HUP dnsmasq 2>/dev/null; }
command -v probe_ext_ip >/dev/null 2>&1 || probe_ext_ip() { curl -s $1 --max-time "${2:-7}" https://api.ipify.org 2>/dev/null; }
command -v probe_egress_ok >/dev/null 2>&1 || probe_egress_ok() { [ -n "$(probe_ext_ip "$1" "$2")" ]; }
command -v seed_host_clear >/dev/null 2>&1 || seed_host_clear() { rm -f "$1" "/tmp/dnsmasq.d/${1##*/}" 2>/dev/null; }
command -v uptime_s >/dev/null 2>&1 || uptime_s() { awk '{print int($1)}' /proc/uptime 2>/dev/null; }
if [ -f "$ENODIA_DIR/nf-i18n.sh" ]; then . "$ENODIA_DIR/nf-i18n.sh"; fi
command -v nf_lang >/dev/null 2>&1 || nf_lang() { echo ru; }
if [ -f "$ENODIA_DIR/clock-lib.sh" ]; then . "$ENODIA_DIR/clock-lib.sh"; fi
if [ -f "$ENODIA_DIR/xray-profile-lib.sh" ]; then . "$ENODIA_DIR/xray-profile-lib.sh"; else
    echo "[meow-transport] нет $ENODIA_DIR/xray-profile-lib.sh — обновите установку" >&2; exit 1
fi
command -v xp_members >/dev/null 2>&1 || { echo "[meow-transport] библиотека профилей Xray старая (нет xp_members)" >&2; exit 1; }

TABLE=1000
TUN=xtun
SOCKS_ADDR=127.0.0.1
SOCKS_PORT=10808
MEOW=$(bin_path meow)
HEV=$(bin_path hev)
CONVERT="$ENODIA_DIR/meow-convert.sh"
MEOW_HOME=${MEOW_HOME:-/tmp/enodia-meow-home}
MEOW_LOG=/tmp/enodia-meow.log
HEV_LOG=/tmp/enodia-hev.log
HEV_PID=/tmp/enodia-hev.pid
MEOW_PID=/tmp/enodia-meow.pid
HEV_YAML="$ENODIA_DIR/hev.yaml"
APPLY_BYPASS="$ENODIA_DIR/apply-bypass.sh"
SEED_CONF="/etc/dnsmasq.d/02-altserver.conf"
TRANSPORT_FLAG="$ENODIA_STATE/.transport"
SWITCH_LOCK=/tmp/enodia-switching.lock
NOTIFY_EVENT="$ENODIA_DIR/notify-event.sh"
DNS1=1.1.1.1
DNS2=8.8.8.8
FWMARK=0x1
MEOW_RUNTIME=/tmp/enodia-meow.yaml

log() { echo "[meow-transport] $*"; }
notify_event() { [ -f "$NOTIFY_EVENT" ] && sh "$NOTIFY_EVENT" "$1" "$2" "$3" "$4" >/dev/null 2>&1; }
proc_alive() { p=$(cat "$1" 2>/dev/null | tr -d ' \r\n'); [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }

meow_src() {
    if [ -n "${ENODIA_SELECTION_INPUT:-}" ]; then printf '%s\n' "$ENODIA_SELECTION_INPUT/xray.json"
    else printf '%s\n' "$ENODIA_STATE/xray.json"; fi
}
meow_server_host() { [ -s "$1" ] && xp_members "$1" hosts; }
meow_endpoint_ip() { xp_members "${2:-$ENODIA_STATE/xray.json}" ips "${1:-$SEED_CONF}"; }

seed_server_dns() {
    _msd_src=${1:-$(meow_src)}
    _msd_hosts=$(meow_server_host "$_msd_src")
    [ -n "$_msd_hosts" ] || { log "не найден адрес прокси-сервера в $_msd_src"; return 1; }
    seed_hosts_dns "$_msd_hosts" "${2:-$SEED_CONF}"
}

# Bypass the exit-node IP itself through the common endpoint publication.
# The typed key keeps xray/<config> so label/endpoint publication and the
# existing Xray selection journal stay compatible.
meow_endpoints() {   # set|warm|clear [slot-id] [slot-config-name]
    _mep_ev=${1:-set}; _mep_slot=${2:-}; _mep_cfg=${3:-}
    case "$_mep_ev" in
        clear) carrier_endpoint "$_mep_slot" '' '' '' '' ;;
        set|warm)
            if [ -n "$_mep_slot" ]; then
                _mep_src=$(slot_srcconf "$_mep_cfg")
                _mep_ip=$(meow_endpoint_ip "$(slot_seed "$_mep_slot")" "$_mep_src")
                _mep_host=$(meow_server_host "$_mep_src")
                _mep_key=$_mep_cfg
            else
                _mep_src=$(meow_src)
                _mep_ip=$(meow_endpoint_ip "$SEED_CONF" "$_mep_src")
                _mep_host=$(meow_server_host "$_mep_src")
                _mep_key=$(head -n 1 "$ENODIA_STATE/.xray-active" 2>/dev/null | tr -d ' \r\n')
            fi
            carrier_endpoint "$_mep_slot" "$_mep_ip" "${_mep_key:+xray/$_mep_key}" '' "$_mep_host" ;;
        *) return 1 ;;
    esac
}

set_meow_dns() {
    if doh_apply_dns tunnel; then
        [ -n "${DOH_APPLY_NOTE:-}" ] && log "DoH: $DOH_APPLY_NOTE"
        return 0
    else
        [ "$?" = 1 ] || return 1
    fi
    dns_marked_upstream "$FWMARK" "$DNS1" "$DNS2"
}
set_direct_dns() {
    for d in "$DNS1" "$DNS2"; do
        iptables -t mangle -D OUTPUT -d "$d" -j MARK --set-mark "$FWMARK" 2>/dev/null
        iptables -t mangle -D OUTPUT -d "$d" -j MARK --set-mark "$FWMARK$PBR_SUFFIX" 2>/dev/null
    done
    if doh_apply_dns direct; then return 0; else [ "$?" = 1 ] || return 1; fi
    dns_upstream_put "$DNS1" "$DNS2"
}

# Convert one xray-configs/*.json to a meow Clash-style YAML and validate it
# without starting a daemon.  No network I/O is performed by meow -t.
meow_prepare_runtime() {   # source xray.json, destination YAML, socks port, home dir
    _mpr_src=$1; _mpr_dst=$2; _mpr_port=$3; _mpr_home=$4
    [ -x "$MEOW" ] || { log "НЕТ бинаря $MEOW — установите компонент Meow"; return 1; }
    [ -s "$_mpr_src" ] || { log "НЕТ конфига $_mpr_src"; return 1; }
    mkdir -p "$_mpr_home" || { log "не удалось создать home $_mpr_home"; return 1; }
    if ! sh "$CONVERT" xray "$_mpr_src" "$_mpr_dst" "$_mpr_port" >>"$MEOW_LOG" 2>&1; then
        log "meow-конвертер отказал для $_mpr_src (см. $MEOW_LOG)"; return 1
    fi
    if ! "$MEOW" -t -d "$_mpr_home" -f "$_mpr_dst" >>"$MEOW_LOG" 2>&1; then
        log "meow -t отверг конфиг $_mpr_dst (см. $MEOW_LOG)"; return 1
    fi
    return 0
}

free_foreign_socks() {
    own=$(cat "$MEOW_PID" 2>/dev/null | tr -d ' \r\n')
    holder=$(netstat -ltnp 2>/dev/null | grep "$SOCKS_ADDR:$SOCKS_PORT " | awk '{print $NF}' | cut -d/ -f1 | head -n 1)
    case "$holder" in ''|*[!0-9]*) return 0 ;; esac
    [ "$holder" = "$own" ] && return 0
    log "socks $SOCKS_PORT держит чужой pid $holder — освобождаю"
    kill "$holder" 2>/dev/null
    i=0; while [ $i -lt 5 ]; do netstat -ltn 2>/dev/null | grep -q "$SOCKS_ADDR:$SOCKS_PORT" || break; sleep 1; i=$((i+1)); done
}

# Run meow strictly as a local SOCKS5 provider.  Low-memory runtime knobs are
# the same ones meow-rs documents for OpenWrt; all writable meow state is kept
# in /tmp, so a daemon never writes service databases to the router flash.
spawn_meow() {
    daemon_log_fresh "$MEOW_LOG"
    MEOW_PUBLISHING=1
    _spm_src=$(meow_src)
    meow_prepare_runtime "$_spm_src" "$MEOW_RUNTIME" "$SOCKS_PORT" "$MEOW_HOME" || return 1
    [ "${1:-}" = seeded ] || seed_server_dns "$_spm_src" || return 1
    meow_endpoints set '' || return 1
    daemon_exec_nofile start-stop-daemon -S -b -m -p "$MEOW_PID" -x /bin/sh -- -c "exec env MIMALLOC_ALLOW_THP=0 MIMALLOC_PURGE_DELAY=0 MIMALLOC_GENERIC_COLLECT=100 TOKIO_WORKER_THREADS=${MEOW_WORKERS:-1} '$MEOW' -d '$MEOW_HOME' -f '$MEOW_RUNTIME' >>'$MEOW_LOG' 2>&1" || return 1
}

start_daemons() {
    local _mw_warm=0 _mw_src
    [ -x "$MEOW" ] || { log "НЕТ бинаря $MEOW — установите компонент Meow"; return 1; }
    [ -x "$HEV" ] || { log "НЕТ бинаря $HEV"; return 1; }
    [ -s "$HEV_YAML" ] || { log "НЕТ $HEV_YAML"; return 1; }
    _mw_src=$(meow_src)
    [ -s "$_mw_src" ] || { log "НЕТ конфига $_mw_src — добавьте Xray/VLESS-сервер"; return 1; }
    [ -s "$CONVERT" ] || { log "НЕТ $CONVERT"; return 1; }

    free_foreign_socks
    if ! proc_alive "$MEOW_PID"; then
        log "запускаю meow…"
        spawn_meow || { log "meow не запущен. Лог:"; tail -n 15 "$MEOW_LOG" 2>/dev/null; return 1; }
    else
        _mw_warm=1
    fi
    if ! daemon_wait_port "$MEOW_PID" meow 15 "$SOCKS_ADDR" "$SOCKS_PORT"; then
        log "meow не слушает $SOCKS_PORT: $DAEMON_WAIT_WHY. Лог:"
        tail -n 15 "$MEOW_LOG" 2>/dev/null
        return 1
    fi
    if command -v slot_socks_is_ours >/dev/null 2>&1; then
        slot_socks_is_ours "$SOCKS_PORT" "$MEOW_PID" || { log "socks $SOCKS_PORT держит ЧУЖОЙ демон — наша meow не забиндила"; return 1; }
    fi
    if [ "$_mw_warm" = 1 ]; then
        MEOW_PUBLISHING=1
        meow_endpoints warm '' || return 1
    fi
    if ! proc_alive "$HEV_PID"; then
        log "запускаю hev (tun2socks)…"
        _mw_hev_yaml=$(hev_main_yaml "$HEV_YAML") || { log "не удалось записать конфиг hev"; return 1; }
        daemon_exec_nofile start-stop-daemon -S -b -m -p "$HEV_PID" -x "$HEV" -- "$_mw_hev_yaml"
    fi
    daemon_wait_dev "$HEV_PID" hev 6 "$TUN" || {
        log "tun $TUN не создан: $DAEMON_WAIT_WHY. Лог hev:"; tail -n 15 "$HEV_LOG" 2>/dev/null; return 1; }
    return 0
}

stop_daemons() {
    if command -v hev_stop >/dev/null 2>&1; then hev_stop "$HEV_PID" || return 1; else start-stop-daemon -K -p "$HEV_PID" 2>/dev/null; fi
    start-stop-daemon -K -p "$MEOW_PID" 2>/dev/null
    ip link del "$TUN" 2>/dev/null
    rm -f "$HEV_PID" "$MEOW_PID" "$MEOW_RUNTIME" 2>/dev/null
    if [ "${MEOW_PUBLISHING:-}" = 1 ] || [ "$(cat "$TRANSPORT_FLAG" 2>/dev/null | tr -d ' \r\n')" = xray ] || [ "${1:-}" = defer ]; then
        seed_host_retire "$SEED_CONF" "${1:-}"
        meow_endpoints clear ''
    fi
}

# Restart only the SOCKS provider; hev and xtun stay.  Selection journal kind is
# xray because the existing journal/config family is reused unchanged.
restart_meow() {   # [config-file, name, seed retire mode]
    local _rm_src _rm_host _rm_ip="" _rm_i
    if [ "$#" -gt 0 ]; then
        _rm_src=$1
        _rm_host=$(meow_server_host "$_rm_src")
        [ -n "$_rm_host" ] || return 2
        if ! is_ipv4 "$_rm_host"; then
            seed_resolve_host "$_rm_host" || return 2
            _rm_ip=$_sh_ip
        fi
    else
        _rm_src=$(meow_src)
        _rm_host=$(meow_server_host "$_rm_src")
        seed_server_dns "$_rm_src" || { log "restart_meow: server-host не резолвится — несущую не трогаю"; return 2; }
    fi
    if [ -n "${2:-}" ]; then
        sel_trial xray "$2" "$1" || return 1
        _rm_src=$(meow_src)
    fi
    start-stop-daemon -K -p "$MEOW_PID" 2>/dev/null
    _rm_i=0; while [ $_rm_i -lt 6 ] && proc_alive "$MEOW_PID"; do sleep 1; _rm_i=$((_rm_i+1)); done
    rm -f "$MEOW_PID" 2>/dev/null
    free_foreign_socks
    if { [ "$#" = 0 ] || { seed_host_dns "$_rm_host" "$SEED_CONF" "$_rm_ip"; }; } &&
       spawn_meow seeded && {
           [ -z "${ENODIA_SELECTION_TOKEN:-}" ] || ! ip link show "$TUN" >/dev/null 2>&1 ||
               carrier_trial_track xray 0 "$TUN" "$(cat "$MEOW_PID" 2>/dev/null)" meow
       } &&
       daemon_wait_port "$MEOW_PID" meow 15 "$SOCKS_ADDR" "$SOCKS_PORT" &&
       { command -v slot_socks_is_ours >/dev/null 2>&1 && slot_socks_is_ours "$SOCKS_PORT" "$MEOW_PID" || [ ! -x /bin/false ]; }; then
        return 0
    fi
    log "restart_meow: ${DAEMON_WAIT_WHY:-не удалось поднять meow}"
    start-stop-daemon -K -p "$MEOW_PID" 2>/dev/null
    rm -f "$MEOW_PID" 2>/dev/null
    seed_host_retire "$SEED_CONF" "${3:-}"
    meow_endpoints clear ''
    return 1
}

cmd_failover() {
    local HEALTH_ALT=1
    local ENODIA_CLIENT_CHECK=1 IP_PROBE_END=$(probe_attempt_end)
    if command -v hev_path_dead >/dev/null 2>&1 && hev_path_dead main; then
        log "meow-failover: путь клиентов через hev мёртв — серверы не перебираю"; return 1
    fi
    if ! ip link show "$TUN" >/dev/null 2>&1; then
        [ "$(cat "$TRANSPORT_FLAG" 2>/dev/null | tr -d ' \r\n')" = xray ] || {
            log "meow-failover: нет $TUN и транспорт не xray — meow не активна"; return 1; }
        log "meow-failover: нет $TUN, но транспорт=xray — несущая (hev) умерла, иду в ФАЗУ 0"
    fi
    cur=$(cat "$ENODIA_STATE/.xray-active" 2>/dev/null | tr -d ' \r\n')
    if IP_PROBE_END=$(( $(_ip_probe_now) + 4 )) cmd_health; then log "meow-failover: транспорт уже здоров — нечего делать"; return 0; fi

    plumbing_down=0
    proc_alive "$MEOW_PID" || plumbing_down=1
    proc_alive "$HEV_PID" || plumbing_down=1
    netstat -ltn 2>/dev/null | grep -q "$SOCKS_ADDR:$SOCKS_PORT" || plumbing_down=1
    if [ "$plumbing_down" = 1 ]; then
        log "meow-failover: несущая (meow/hev/socks) мертва → ЧИНЮ на месте, серверы НЕ перебираю"
        proc_alive "$HEV_PID" || { start-stop-daemon -K -p "$HEV_PID" 2>/dev/null; ip link del "$TUN" 2>/dev/null; }
        if start_daemons; then
            apply_meow_routing || return 1
            ct_flush_route "$FWMARK" "$TABLE"
            if cmd_health && set_meow_dns; then
                log "meow-failover: несущая восстановлена на текущем сервере ${cur:-?} — перебор не понадобился"
                return 0
            fi
        fi
        log "meow-failover: починка несущей не помогла — перехожу к перебору серверов"
    fi

    tried=""; dns_dead=0; _hfwl=0; _hfr_touched=0
    _hfw=0
    command -v wan_probe_ok >/dev/null 2>&1 && command -v wan_recheck >/dev/null 2>&1 && wan_probe_ok && _hfw=1
    if command -v server_candidates >/dev/null 2>&1; then
        _hf_files=$(server_candidates xray "$ENODIA_STATE"/xray-configs/*.json)
    else
        _hf_files=$(printf '%s\n' "$ENODIA_STATE"/xray-configs/*.json)
    fi
    _hfr_cursor="$MEOW_PID.reserve-cursor"
    _hf_files=$(probe_reserve_order "$_hfr_cursor" "$_hf_files")
    while IFS= read -r f <&8; do
        _ip_probe_timeout 16 >/dev/null || break
        [ -f "$f" ] || continue
        carrier_barred && { log "meow-failover: VPN выключили вручную — прерываю перебор"; break; }
        name=$(basename "$f" .json)
        [ "$name" = "$cur" ] && continue
        if [ "$dns_dead" = 1 ] && ! is_ipv4 "$(meow_server_host "$f")"; then
            log "meow-failover: пропускаю $name — сервер задан именем, а DNS сейчас мёртв"; continue
        fi
        if ! sh "$CONVERT" check "$f" >>"$MEOW_LOG" 2>&1; then
            log "meow-failover: пропускаю $name — не простой VLESS-профиль для meow"; continue
        fi
        log "meow-failover: пробую $name…"
        ( umask 077; printf '%s\n' "$f" > "$_hfr_cursor" )
        DAEMON_WAIT_END=$IP_PROBE_END restart_meow "$f" "$name" defer; rc=$?
        [ "$rc" = 2 ] || _hfr_touched=1
        [ "$rc" = 2 ] && { dns_dead=1; log "meow-failover: $name не резолвится — DNS мёртв"; }
        if [ "$rc" = 0 ] && { ip link show "$TUN" >/dev/null 2>&1 || { start_daemons && apply_meow_routing; }; } &&
            cmd_health && set_meow_dns && sel_trial_accept; then
            rm -f "$_hfr_cursor"
            seed_dns_reload_pending
            ct_flush_route "$FWMARK" "$TABLE"
            ip=$(probe_ext_ip "--socks5-hostname $SOCKS_ADDR:$SOCKS_PORT" 8)
            log "meow-failover OK: встал на $name (egress ${ip:-?})"
            notify_event "meow-failover-ok" 1800 "VLESS/meow failover -> $name" \
                "VLESS/meow server ${cur:-?} stopped responding. The router switched to backup config: $name. External IP: ${ip:-unknown}."
            return 0
        fi
        sel_trial_recover || return 4
        tried="$tried $name"
        if [ "$_hfw" = 1 ] && ! wan_probe_ok && ! wan_recheck; then
            _hfwl=1; log "meow-failover: интернет через WAN пропал посреди перебора — прерываю"; break
        fi
    done 8<<EOF
$_hf_files
EOF
    [ "$_hfr_touched" = 0 ] || seed_dns_reload_pending
    carrier_barred && { log "meow-failover: перебор прерван — VPN выключен вручную"; return 1; }
    [ "$_hfwl" = 1 ] || log "meow-failover FAIL: ни один резерв не поднялся (пробовал:${tried:- нет})"
    return 1
}

apply_meow_routing() {
    ip link set "$TUN" up 2>/dev/null || return 1
    ipt_top FORWARD -o "$TUN" -j ACCEPT || return 1
    ipt_top FORWARD -i "$TUN" -j ACCEPT || return 1
    if [ -n "${ENODIA_SELECTION_TOKEN:-}" ]; then
        carrier_trial_track xray 0 "$TUN" "$(cat "$MEOW_PID" 2>/dev/null)" meow || return 1
    fi
    ip route replace default dev "$TUN" table "$TABLE"
}

cmd_up() {
    if ! start_daemons; then
        log "запуск не удался — несущая не поднята"
        stop_daemons
        return 1
    fi
    apply_meow_routing && set_meow_dns || { cmd_down preserve-dns; return 1; }
    [ "$(cat "$TRANSPORT_FLAG" 2>/dev/null | tr -d ' \r\n')" = xray ] || echo xray > "$TRANSPORT_FLAG"
    rm -f /tmp/enodia-watchdog.xstate /tmp/enodia-failover-episode 2>/dev/null
    carrier_up_mark
    if command -v hev_dead_clear >/dev/null 2>&1; then hev_dead_clear main; fi
    ct_flush
    log "транспорт = XRAY (движок meow, VLESS через SOCKS SOCKS=$SOCKS_ADDR:$SOCKS_PORT → $TUN, table $TABLE). Общие правила сохранены."
    cmd_status
}

cmd_down() {
    stop_daemons defer || return 1
    iptables -D FORWARD -o "$TUN" -j ACCEPT 2>/dev/null
    iptables -D FORWARD -i "$TUN" -j ACCEPT 2>/dev/null
    _down_rc=0
    if command -v tun_flush_routes >/dev/null 2>&1; then
        tun_flush_routes "$TABLE" || _down_rc=1
    elif ! ip route flush table "$TABLE" 2>/dev/null; then
        if command -v ip_routes_absent >/dev/null 2>&1; then
            ip_routes_absent "$TABLE" || _down_rc=1
        else
            _down_rt=$(LC_ALL=C ip route show table "$TABLE" 2>&1)
            case "$?:$_down_rt" in 0:|[1-9]*:*'FIB table does not exist'*) ;; *) _down_rc=1 ;; esac
        fi
    fi
    if [ "${1:-}" != preserve-dns ]; then set_direct_dns; [ "$?" = 0 ] || _down_rc=1; fi
    ct_flush
    rm -f /tmp/enodia-watchdog.xstate /tmp/enodia-failover-episode 2>/dev/null
    [ "$_down_rc" = 0 ] || return "$_down_rc"
    log "meow-несущая снята (релинквиш) -> прямой режим (fail-open)"
}

cmd_status() {
    t=; [ -f "$TRANSPORT_FLAG" ] && t=$(cat "$TRANSPORT_FLAG" | tr -d ' \r\n')
    echo "=== транспорт: ${t:-(флаг пуст)} · движок VLESS: meow ==="
    echo "--- default в table $TABLE ---"; ip route show table "$TABLE" 2>/dev/null | grep default
    echo "--- демоны ---"
    proc_alive "$MEOW_PID" && echo "meow: pid $(cat "$MEOW_PID" 2>/dev/null) жив" || echo "meow: не запущен"
    proc_alive "$HEV_PID" && echo "hev:  pid $(cat "$HEV_PID" 2>/dev/null) жив" || echo "hev:  не запущен"
    echo "--- tun $TUN ---"; ip -o link show "$TUN" 2>/dev/null || echo "нет"
    echo "--- socks $SOCKS_ADDR:$SOCKS_PORT ---"; netstat -ltn 2>/dev/null | grep "$SOCKS_PORT" || echo "не слушает"
    if [ "$t" = xray ]; then
        echo "--- egress через meow socks ---"
        probe_ext_ip "--socks5-hostname $SOCKS_ADDR:$SOCKS_PORT" 8; echo
    fi
    echo "--- awg0 (тёплый резерв) ---"; ip link show awg0 >/dev/null 2>&1 && echo "поднят" || echo "нет"
}

cmd_health() {
    local PROBE_EGRESS_LAST=
    t=awg; [ -f "$TRANSPORT_FLAG" ] && t=$(cat "$TRANSPORT_FLAG" | tr -d ' \r\n')
    [ "$t" = xray ] || return 0
    proc_alive "$MEOW_PID" || { log "health: meow не жив"; return 1; }
    proc_alive "$HEV_PID" || { log "health: hev не жив"; return 1; }
    ip link show "$TUN" >/dev/null 2>&1 || { log "health: нет $TUN"; return 1; }
    if [ "${ENODIA_CLIENT_CHECK:-0}" = 1 ]; then hev_accept; return; fi
    probe_egress_ok "--socks5-hostname $SOCKS_ADDR:$SOCKS_PORT" 8 "${HEALTH_ALT:-1}" || { log "health: проба egress пуста"; return 1; }
    command -v hev_path_check >/dev/null 2>&1 || return 0
    PROBE_EGRESS_HINT=${PROBE_EGRESS_LAST:-} hev_path_check apply_meow_routing
}

# ---- slots -----------------------------------------------------------------
if [ -f "$ENODIA_DIR/slot-tun-lib.sh" ]; then . "$ENODIA_DIR/slot-tun-lib.sh"; else SLOT_LIB_MISSING=1; fi
command -v hev_main_yaml >/dev/null 2>&1 || hev_main_yaml() { printf '%s\n' "$1"; }
slot_lib_ok() { [ -z "$SLOT_LIB_MISSING" ] && return 0
    echo "[meow] слот-слой недоступен: нет $ENODIA_DIR/slot-tun-lib.sh" >&2; return 1; }
slot_srcconf() { echo "$ENODIA_STATE/xray-configs/$1.json"; }
slot_conf() { echo "/tmp/enodia-meow-s$1.yaml"; }
slot_meow_pid() { echo "/tmp/enodia-meow-s$1.pid"; }
slot_meow_log() { echo "/tmp/enodia-meow-s$1.log"; }
slot_meow_home() { echo "/tmp/enodia-meow-home-s$1"; }
slot_seed() { echo "/etc/dnsmasq.d/02-altserver-s$1.conf"; }

slot_gen_conf() {   # id, config-name
    _sgc_id=$1; _sgc_src=$(slot_srcconf "$2"); _sgc_dst=$(slot_conf "$_sgc_id"); _sgc_port=$(slot_socks_port "$_sgc_id")
    [ -s "$_sgc_src" ] || { log "слот №$_sgc_id: нет $_sgc_src"; return 1; }
    meow_prepare_runtime "$_sgc_src" "$_sgc_dst" "$_sgc_port" "$(slot_meow_home "$_sgc_id")" || return 1
    return 0
}

slot_start_daemons() {   # id, config-name
    _ssd_id=$1; _ssd_cfg=$2; _ssd_port=$(slot_socks_port "$_ssd_id"); _ssd_pid=$(slot_meow_pid "$_ssd_id"); _ssd_log=$(slot_meow_log "$_ssd_id"); _ssd_home=$(slot_meow_home "$_ssd_id")
    [ -x "$MEOW" ] || { log "слот №$_ssd_id: НЕТ $MEOW"; return 1; }
    [ -x "$HEV" ] || { log "слот №$_ssd_id: НЕТ hev"; return 1; }
    if command -v go_slot_road_before >/dev/null 2>&1; then go_slot_road_before xray "$_ssd_cfg" "$_ssd_id" || return 7; fi
    if ! proc_alive "$_ssd_pid"; then slot_gen_conf "$_ssd_id" "$_ssd_cfg" || return 1; fi
    _ssd_src=$(slot_srcconf "$_ssd_cfg")
    _ssd_host=$(meow_server_host "$_ssd_src")
    [ -n "$_ssd_host" ] || { log "слот №$_ssd_id: не найден адрес сервера"; return 1; }
    seed_hosts_dns "$_ssd_host" "$(slot_seed "$_ssd_id")" || return 1
    meow_endpoints set "$_ssd_id" "$_ssd_cfg" || return 1
    slot_free_socks "$_ssd_id" "$_ssd_pid"
    if ! proc_alive "$_ssd_pid"; then
        mkdir -p "$_ssd_home" || return 1
        log "слот №$_ssd_id: запускаю meow на socks :$_ssd_port (конфиг $_ssd_cfg)…"
        daemon_log_fresh "$_ssd_log"
        daemon_exec_nofile start-stop-daemon -S -b -m -p "$_ssd_pid" -x /bin/sh -- -c "exec env MIMALLOC_ALLOW_THP=0 MIMALLOC_PURGE_DELAY=0 MIMALLOC_GENERIC_COLLECT=100 TOKIO_WORKER_THREADS=${MEOW_WORKERS:-1} '$MEOW' -d '$_ssd_home' -f '$(slot_conf "$_ssd_id")' >>'$_ssd_log' 2>&1" || return 1
    fi
    if ! slot_wait_socks "$_ssd_port" "$_ssd_pid" meow 15; then
        log "слот №$_ssd_id: meow не слушает :$_ssd_port ($DAEMON_WAIT_WHY). Лог:"; tail -n 15 "$_ssd_log" 2>/dev/null
        return 1
    fi
    slot_socks_is_ours "$_ssd_port" "$_ssd_pid" || { log "слот №$_ssd_id: socks держит ЧУЖОЙ демон"; return 1; }
    slot_hev_up "$_ssd_id"
}

slot_stop_daemons() {
    _stm_id=$1
    slot_hev_down "$_stm_id" || return 1
    start-stop-daemon -K -p "$(slot_meow_pid "$_stm_id")" 2>/dev/null
    rm -f "$(slot_meow_pid "$_stm_id")" 2>/dev/null
    seed_host_retire "$(slot_seed "$_stm_id")"
    meow_endpoints clear "$_stm_id"
}

cmd_slot_up() {
    _sui_id=$1; _sui_cfg=$2
    case "$_sui_id" in [2-7]) ;; *) log "слот: id = 2..7"; return 1 ;; esac
    [ -n "$_sui_cfg" ] && [ "$_sui_cfg" != "-" ] || { log "слот №$_sui_id: не задан конфиг сервера"; return 1; }
    slot_start_daemons "$_sui_id" "$_sui_cfg"; _sui_rc=$?
    [ "$_sui_rc" != 7 ] || return 7
    if [ "$_sui_rc" != 0 ]; then
        log "слот №$_sui_id: meow-несущая не поднялась -> выход живёт по fallback-политике"
        slot_stop_daemons "$_sui_id"
        rm -f "$(slot_conf "$_sui_id")" 2>/dev/null
        return 1
    fi
    slot_apply_routing "$_sui_id" || { cmd_slot_down "$_sui_id"; return 1; }
    ct_flush_slot "$_sui_id"
    log "слот №$_sui_id: meow-несущая $(slot_tun "$_sui_id") в table $(slot_table "$_sui_id") (конфиг $_sui_cfg)"
    return 0
}
cmd_slot_down() {
    _sdi_id=$1
    case "$_sdi_id" in [2-7]) ;; *) log "слот: id = 2..7"; return 1 ;; esac
    _sdi_rc=0
    slot_remove_routing "$_sdi_id" || _sdi_rc=1
    slot_stop_daemons "$_sdi_id" || _sdi_rc=1
    rm -f "$(slot_conf "$_sdi_id")" "$(slot_hev_yaml "$_sdi_id")" 2>/dev/null || _sdi_rc=1
    ct_flush_slot "$_sdi_id" || _sdi_rc=1
    [ "$_sdi_rc" = 0 ] && log "слот №$_sdi_id: meow-несущая снята"
    return "$_sdi_rc"
}
cmd_slot_health() {
    local PROBE_EGRESS_LAST=
    _shl_id=$1
    case "$_shl_id" in [2-7]) ;; *) return 1 ;; esac
    proc_alive "$(slot_meow_pid "$_shl_id")" || { log "слот №$_shl_id health: meow не жив"; return 1; }
    proc_alive "$(slot_hev_pid "$_shl_id")" || { log "слот №$_shl_id health: hev не жив"; return 1; }
    ip link show "$(slot_tun "$_shl_id")" >/dev/null 2>&1 || { log "слот №$_shl_id health: нет $(slot_tun "$_shl_id")"; return 1; }
    probe_egress_ok "--socks5-hostname $SOCKS_ADDR:$(slot_socks_port "$_shl_id")" 8 "${HEALTH_ALT:-1}" || { log "слот №$_shl_id health: проба egress пуста"; return 1; }
    command -v slot_hev_path_check >/dev/null 2>&1 || return 0
    PROBE_EGRESS_HINT=${PROBE_EGRESS_LAST:-} slot_hev_path_check "$_shl_id"
}

case "$1" in
    up)       carrier_run cmd_down cmd_up ;;
    down)     cmd_down ;;
    selection-release) carrier_trial_down "$(cat "$MEOW_PID" 2>/dev/null)" meow "$TABLE" cmd_down "$3" ;;
    cold)     : ;;
    status)   cmd_status ;;
    health)   carrier_run cmd_down cmd_health ;;
    failover) carrier_run -l "$SWITCH_LOCK" cmd_down cmd_failover ;;
    dns)      if carrier_barred; then set_direct_dns; else set_meow_dns; fi ;;
    endpoint) [ -f "${2:-}" ] && xp_members "$2" endpoints ;;
    access-purge|meta-warm|slot-firewall|redir-refresh|redir-hev|redir-stop) : ;;
    slot-up)     slot_lib_ok || exit 2; carrier_run -s xray cmd_slot_down cmd_slot_up "$2" "$3" ;;
    slot-down)   slot_lib_ok || exit 2; cmd_slot_down "$2" ;;
    slot-health) slot_lib_ok || exit 2; carrier_run -s xray cmd_slot_down cmd_slot_health "$2" ;;
    slot-iface)  slot_lib_ok || exit 2; slot_tun "$2" ;;
    *) echo "usage: $0 up|down|cold|status|health|failover|dns|endpoint|slot-up <id> <cfg>|slot-down <id>|slot-health <id>|slot-iface <id>" >&2; exit 2 ;;
esac
