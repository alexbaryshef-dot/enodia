#!/bin/sh
# meow-convert.sh — convert Enodia's simple VLESS Xray JSON profile into the
# Clash/Mihomo-style YAML consumed by meow-rs.
#
# This is deliberately a narrow converter, not an Xray profile emulator:
#   * exactly one outbound, protocol vless;
#   * no routing rules, balancers or observatory;
#   * the VLESS transports meow-rs accepts on this build:
#     tcp (+ Vision), ws, grpc, h2, httpupgrade, xhttp (stream-one).
# A full Xray profile must keep using the Xray engine.  We refuse it instead
# of silently dropping provider routing/balancers.
#
# The listener created here is always local SOCKS5 on 127.0.0.1:<port> with
# UDP enabled.  meow-rs must not own tun/tproxy/redir or firewall rules:
# Enodia's common iptables/ipset marking and hev keep that job.
#
# Usage:
#   meow-convert.sh xray <xray.json> <out.yaml> [port]
#   meow-convert.sh check <xray.json>
#   meow-convert.sh link <vless://...> <out.yaml> [port]
#   meow-convert.sh subscription <links-file> <out-dir> [prefix] [port]
#   meow-convert.sh hy2 <hysteria2.yaml> <out.yaml> [port]
#
# `jsonfilter` (libubox) is already a hard dependency of Enodia's Xray profile
# path and is used here on the router.  No Python/jq is required on-device.

set -u

JF=${JF:-jsonfilter}
PORT=10808
SRC=
TMP=

msg() { printf 'meow-convert: %s\n' "$*" >&2; }
fail() { msg "$*"; exit 1; }
cleanup() { [ -z "$TMP" ] || rm -f "$TMP" 2>/dev/null; }
trap cleanup EXIT HUP INT TERM

need_jf() {
    command -v "$JF" >/dev/null 2>&1 || fail "jsonfilter не найден (нужен libubox jsonfilter)"
}

# YAML single-quoted scalar: backslashes are literal, only a quote needs
# doubling.  Control line breaks are flattened (config fields are one-line).
yq() {
    _yq=$(printf '%s' "$1" | tr '\r\n' '  ' | sed "s/'/''/g")
    printf "'%s'\n" "$_yq"
}

# Strip the optional surrounding quotes of one scalar read from Enodia's
# native Hysteria2 YAML.  Older Enodia profiles quote auth/SNI, newer ones
# do not; both are legal YAML and both must work here.
yaml_unquote() {
    _yuq=$1
    case "$_yuq" in
        \"*\") _yuq=${_yuq#\"}; _yuq=${_yuq%\"} ;;
        \'*\') _yuq=${_yuq#\'}; _yuq=${_yuq%\'} ;;
    esac
    printf '%s' "$_yuq"
}

jget() {
    "$JF" -i "$SRC" -e "$1" 2>/dev/null | head -n 1 | tr -d '\r'
}

jarr() {
    "$JF" -i "$SRC" -e "$1" 2>/dev/null | tr -d '\r'
}

bool_true() {
    case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
        true|1|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

port_ok() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    [ "$1" -ge 1 ] 2>/dev/null && [ "$1" -le 65535 ] 2>/dev/null
}

# Render one simple VLESS outbound.  The caller has already opened the output
# redirection, so stdout is the YAML document.
render_xray() {
    ob='@.outbounds[0]'
    ss="$ob.streamSettings"

    proto=$(jget "$ob.protocol" | tr 'A-Z' 'a-z')
    [ "$proto" = vless ] || fail "outbound protocol '$proto' не поддерживается meow-конвертером (нужен vless)"

    # Exactly one outbound.  Routing/balancers/observatory are Xray features
    # that meow cannot reproduce; refuse rather than lose provider policy.
    second_out=$(jarr '@.outbounds[1].protocol' | head -n1)
    if [ -n "$second_out" ]; then
        fail "в профиле несколько outbounds — это полный Xray-профиль, оставьте его на движке Xray"
    fi
    if [ -n "$(jarr '@.outbounds[0].proxySettings.tag' | head -n1)" ] || \
       [ -n "$(jarr '@.routing.rules[0]' | head -n1)" ] || \
       [ -n "$(jarr '@.routing.balancers[0]' | head -n1)" ] || \
       [ -n "$(jarr '@.observatory.subjectSelector' | head -n1)" ]; then
        fail "в профиле есть routing/balancers/observatory — meow не исполняет Xray-маршрутизацию, оставьте профиль на Xray"
    fi

    # vnext is what Enodia's browser and subscription generators emit; accept
    # the flat newer Xray form too, for simple profiles made by another tool.
    addr=$(jget "$ob.settings.vnext[0].address")
    port=$(jget "$ob.settings.vnext[0].port")
    uuid=$(jget "$ob.settings.vnext[0].users[0].id")
    flow=$(jget "$ob.settings.vnext[0].users[0].flow")
    enc=$(jget "$ob.settings.vnext[0].users[0].encryption")
    if [ -z "$addr" ]; then
        addr=$(jget "$ob.settings.address")
        port=$(jget "$ob.settings.port")
        uuid=$(jget "$ob.settings.id")
        [ -n "$flow" ] || flow=$(jget "$ob.settings.flow")
        [ -n "$enc" ] || enc=$(jget "$ob.settings.encryption")
    fi
    [ -n "$addr" ] || fail "не найден адрес VLESS-сервера"
    port_ok "$port" || fail "некорректный порт VLESS-сервера '$port'"
    [ -n "$uuid" ] || fail "не найден UUID VLESS-пользователя"

    net=$(jget "$ss.network")
    [ -n "$net" ] || net=$(jget "$ss.method")
    [ -n "$net" ] || net=tcp
    net=$(printf '%s' "$net" | tr 'A-Z' 'a-z')
    case "$net" in
        raw|tcp) net=tcp ;;
        websocket) net=ws ;;
        splithttp) net=xhttp ;;
    esac
    case "$net" in tcp|ws|grpc|h2|httpupgrade|xhttp) ;; *)
        fail "транспорт '$net' не поддерживается meow-конвертером" ;;
    esac

    sec=$(jget "$ss.security" | tr 'A-Z' 'a-z')
    [ -n "$sec" ] || sec=none
    case "$sec" in none|tls|reality) ;; xtls) sec=tls ;; *)
        fail "security '$sec' не поддерживается meow-конвертером" ;;
    esac

    # Flow / VLESS encryption values are part of the wire contract.  Leave
    # validation of exotic values to meow -t; only normalise the historical
    # UDP/443 suffix which is local policy, not a wire value.
    case "$flow" in
        xtls-rprx-vision-udp443) flow=xtls-rprx-vision ;;
    esac
    [ -n "$enc" ] || enc=none

    sni=
    fp=
    insecure=
    if [ "$sec" = reality ]; then
        sni=$(jget "$ss.realitySettings.serverName")
        fp=$(jget "$ss.realitySettings.fingerprint")
        [ -n "$fp" ] || fp=chrome
        pub=$(jget "$ss.realitySettings.publicKey")
        [ -n "$pub" ] || pub=$(jget "$ss.realitySettings.password")
        sid=$(jget "$ss.realitySettings.shortId")
        [ -n "$sid" ] || sid=$(jget "$ss.realitySettings.short_id")
        mldsa=$(jget "$ss.realitySettings.mldsa65Verify")
        [ -n "$pub" ] || fail "REALITY-профиль без publicKey/password"
    elif [ "$sec" = tls ]; then
        sni=$(jget "$ss.tlsSettings.serverName")
        fp=$(jget "$ss.tlsSettings.fingerprint")
        insecure=$(jget "$ss.tlsSettings.allowInsecure")
        [ -n "$insecure" ] || insecure=$(jget "$ss.tlsSettings.insecure")
    fi

    printf '# generated by Enodia meow-convert.sh from an Xray VLESS profile\n'
    printf 'mode: rule\n'
    printf 'log-level: warning\n'
    printf 'bind-address: '; yq "127.0.0.1"
    printf 'socks-port: %s\n' "$PORT"
    printf 'max-connections: 1024\n'
    printf 'tcp-idle-timeout: 300\n'
    printf 'proxies:\n'
    printf '  - name: "proxy"\n'
    printf '    type: vless\n'
    printf '    server: '; yq "$addr"
    printf '    port: %s\n' "$port"
    printf '    uuid: '; yq "$uuid"
    printf '    network: '; yq "$net"
    printf '    udp: true\n'
    if [ "$sec" != none ]; then
        printf '    tls: true\n'
    fi
    if [ -n "$flow" ]; then
        printf '    flow: '; yq "$flow"
    fi
    if [ -n "$enc" ] && [ "$enc" != none ]; then
        printf '    encryption: '; yq "$enc"
    fi
    if [ -n "$sni" ]; then
        printf '    servername: '; yq "$sni"
    fi
    if [ -n "$fp" ]; then
        printf '    client-fingerprint: '; yq "$fp"
    fi
    if [ -n "$insecure" ] && bool_true "$insecure"; then
        printf '    skip-cert-verify: true\n'
    fi

    # ALPN: meow expects an array.  Every non-empty line is one entry.
    if [ "$sec" = tls ]; then
        _alpn=$(jarr "$ss.tlsSettings.alpn[*]")
        if [ -n "$_alpn" ]; then
            printf '    alpn:\n'
            _oldifs=$IFS
            IFS='
'
            for _a in $_alpn; do
                [ -n "$_a" ] || continue
                printf '      - '; yq "$_a"
            done
            IFS=$_oldifs
        fi
    fi

    if [ "$sec" = reality ]; then
        printf '    reality-opts:\n'
        printf '      public-key: '; yq "$pub"
        printf '      short-id: '; yq "$sid"
        if [ -n "$mldsa" ]; then
            printf '      mldsa65-verify: '; yq "$mldsa"
        fi
    fi

    case "$net" in
        ws)
            _path=$(jget "$ss.wsSettings.path"); [ -n "$_path" ] || _path=/
            _host=$(jget "$ss.wsSettings.headers.Host")
            printf '    ws-opts:\n'
            printf '      path: '; yq "$_path"
            if [ -n "$_host" ]; then
                printf '      headers:\n'
                printf '        Host: '; yq "$_host"
            fi
            ;;
        grpc)
            _svc=$(jget "$ss.grpcSettings.serviceName")
            printf '    grpc-opts:\n'
            printf '      grpc-service-name: '; yq "${_svc:-GunService}"
            ;;
        h2)
            _path=$(jget "$ss.httpSettings.path"); [ -n "$_path" ] || _path=/
            [ -n "$_path" ] || _path=$(jget "$ss.h2Settings.path")
            printf '    h2-opts:\n'
            printf '      path: '; yq "${_path:-/}"
            _h2hosts=$(jarr "$ss.httpSettings.host[*]")
            [ -n "$_h2hosts" ] || _h2hosts="$addr"
            printf '      host:\n'
            _oldifs=$IFS
            IFS='
'
            for _a in $_h2hosts; do
                [ -n "$_a" ] || continue
                printf '        - '; yq "$_a"
            done
            IFS=$_oldifs
            ;;
        httpupgrade)
            _path=$(jget "$ss.httpupgradeSettings.path"); [ -n "$_path" ] || _path=/
            _host=$(jget "$ss.httpupgradeSettings.host")
            printf '    http-upgrade-opts:\n'
            printf '      path: '; yq "$_path"
            if [ -n "$_host" ]; then
                printf '      host: '; yq "$_host"
            fi
            ;;
        xhttp)
            _path=$(jget "$ss.xhttpSettings.path"); [ -n "$_path" ] || _path=$(jget "$ss.splithttpSettings.path"); [ -n "$_path" ] || _path=/
            _host=$(jget "$ss.xhttpSettings.host"); [ -n "$_host" ] || _host=$(jget "$ss.splithttpSettings.host")
            _mode=$(jget "$ss.xhttpSettings.mode"); [ -n "$_mode" ] || _mode=$(jget "$ss.splithttpSettings.mode")
            [ -n "$_mode" ] || _mode=stream-one
            case "$_mode" in auto|'') _mode=stream-one ;; esac
            printf '    xhttp-opts:\n'
            printf '      path: '; yq "$_path"
            printf '      mode: '; yq "$_mode"
            if [ -n "$_host" ]; then
                printf '      host: '; yq "$_host"
            fi
            ;;
    esac

    printf 'rules:\n'
    printf '  - MATCH,proxy\n'
}

convert_xray() {
    SRC=$1
    dst=$2
    PORT=${3:-10808}
    [ -s "$SRC" ] || fail "нет файла профиля: $SRC"
    port_ok "$PORT" || fail "некорректный SOCKS-порт '$PORT'"
    need_jf
    # Validation and YAML go into one temporary file beside the destination,
    # then the destination is replaced atomically only on success.
    TMP="${dst}.tmp.$$"
    ( umask 077; render_xray ) > "$TMP" 2>"${TMP}.err" || {
        _err=$(cat "${TMP}.err" 2>/dev/null)
        rm -f "${TMP}.err" 2>/dev/null
        fail "${_err:-не удалось преобразовать профиль}"
    }
    rm -f "${TMP}.err" 2>/dev/null
    chmod 600 "$TMP" 2>/dev/null
    mv -f "$TMP" "$dst" || fail "не удалось записать $dst"
    TMP=
}

# Minimal VLESS share-link reader.  It intentionally does not attempt to be a
# general subscription parser (Enodia's subs-import.sh already does that and
# feeds the Xray JSON path).  This helper is for converting individual links.
urldec() {
    printf '%b' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/%\(..\)/\\x\1/g')"
}

emit_link_proxy() {
    link=$1
    body=${link#vless://}
    case "$body" in *://*) fail "это не одиночная vless:// ссылка" ;; esac
    body=${body%%#*}
    query=
    case "$body" in *\?*) query=${body#*\?}; body=${body%%\?*} ;; esac
    case "$body" in *@*) : ;; *) fail "нет uuid@host:port в vless://" ;; esac
    uuid=$(urldec "${body%%@*}")
    hp=${body#*@}
    case "$hp" in
        \[*\]:*) host=${hp#\[}; host=${host%%\]*}; port=${hp#*\]:} ;;
        *:*) host=${hp%:*}; port=${hp##*:} ;;
        *) fail "нет порта в vless://" ;;
    esac
    port_ok "$port" || fail "некорректный порт в vless://"
    [ -n "$uuid" ] || fail "пустой UUID в vless://"

    net=tcp; sec=none; flow=; enc=none; sni=; fp=; pub=; sid=; mldsa=
    path=/; hosthdr=; svc=; mode=stream-one; alpn=
    oldifs=$IFS; IFS='&'
    for kv in $query; do
        [ -n "$kv" ] || continue
        k=${kv%%=*}; v=$(urldec "${kv#*=}")
        case "$k" in
            type|network) net=$v ;;
            security) sec=$v ;;
            flow) flow=$v ;;
            encryption) enc=$v ;;
            sni|serverName) sni=$v ;;
            fp) fp=$v ;;
            pbk) pub=$v ;;
            sid) sid=$v ;;
            path) path=$v ;;
            host) hosthdr=$v ;;
            serviceName) svc=$v ;;
            mode) mode=$v ;;
            alpn) alpn=$v ;;
        esac
    done
    IFS=$oldifs
    net=$(printf '%s' "$net" | tr 'A-Z' 'a-z')
    case "$net" in raw|tcp) net=tcp ;; websocket) net=ws ;; splithttp) net=xhttp ;; esac
    sec=$(printf '%s' "$sec" | tr 'A-Z' 'a-z')
    [ "$sec" = xtls ] && sec=tls
    case "$sec" in none|tls|reality) ;; *) fail "security '$sec' не поддерживается" ;; esac
    case "$net" in tcp|ws|grpc|h2|httpupgrade|xhttp) ;; *) fail "транспорт '$net' не поддерживается" ;; esac
    [ "$sec" = reality ] || [ "$sec" = tls ] || [ -z "$sni" ] || true
    [ -n "$fp" ] || [ "$sec" != reality ] || fp=chrome
    [ -n "$mode" ] || mode=stream-one
    [ "$mode" = auto ] && mode=stream-one

    printf '# generated by Enodia meow-convert.sh from a vless:// link\n'
    printf 'mode: rule\n'
    printf 'log-level: warning\n'
    printf 'bind-address: '; yq "127.0.0.1"
    printf 'socks-port: %s\n' "$PORT"
    printf 'max-connections: 1024\n'
    printf 'tcp-idle-timeout: 300\n'
    printf 'proxies:\n'
    printf '  - name: "proxy"\n'
    printf '    type: vless\n'
    printf '    server: '; yq "$host"
    printf '    port: %s\n' "$port"
    printf '    uuid: '; yq "$uuid"
    printf '    network: '; yq "$net"
    printf '    udp: true\n'
    [ "$sec" = none ] || printf '    tls: true\n'
    [ -z "$flow" ] || { printf '    flow: '; yq "$flow"; }
    [ "$enc" = none ] || [ -z "$enc" ] || { printf '    encryption: '; yq "$enc"; }
    [ -z "$sni" ] || { printf '    servername: '; yq "$sni"; }
    [ -z "$fp" ] || { printf '    client-fingerprint: '; yq "$fp"; }
    if [ "$sec" = reality ]; then
        [ -n "$pub" ] || fail "REALITY-ссылка без pbk"
        printf '    reality-opts:\n'
        printf '      public-key: '; yq "$pub"
        printf '      short-id: '; yq "$sid"
    fi
    if [ -n "$alpn" ] && [ "$sec" = tls ]; then
        printf '    alpn:\n'
        oldifs=$IFS; IFS=,
        for _a in $alpn; do
            [ -n "$_a" ] || continue
            printf '      - '; yq "$_a"
        done
        IFS=$oldifs
    fi
    case "$net" in
        ws)
            printf '    ws-opts:\n'
            printf '      path: '; yq "$path"
            if [ -n "$hosthdr" ]; then
                printf '      headers:\n'
                printf '        Host: '; yq "$hosthdr"
            fi ;;
        grpc)
            printf '    grpc-opts:\n'
            printf '      grpc-service-name: '; yq "${svc:-GunService}" ;;
        h2)
            printf '    h2-opts:\n'
            printf '      path: '; yq "$path"
            printf '      host:\n'
            printf '        - '; yq "${hosthdr:-$host}" ;;
        httpupgrade)
            printf '    http-upgrade-opts:\n'
            printf '      path: '; yq "$path"
            [ -z "$hosthdr" ] || { printf '      host: '; yq "$hosthdr"; } ;;
        xhttp)
            printf '    xhttp-opts:\n'
            printf '      path: '; yq "$path"
            printf '      mode: '; yq "$mode"
            [ -z "$hosthdr" ] || { printf '      host: '; yq "$hosthdr"; } ;;
    esac
    printf 'rules:\n'
    printf '  - MATCH,proxy\n'
}

# Enodia's Hysteria2 profiles are native client YAML
# (server: host:port, auth, tls.sni/insecure, socks5.listen).  meow takes the
# Clash form instead; this narrow converter is deliberately limited to the
# fields Furk/Enodia profiles use.  Unknown keys are refused, not dropped.
convert_hy2() {
    _h2src=$1
    [ -s "$_h2src" ] || fail "нет Hysteria2-профиля: $_h2src"
    for _h2key in $(sed -n 's/^\([A-Za-z][A-Za-z0-9_-]*\):.*/\1/p' "$_h2src" | sort -u); do
        case "$_h2key" in
            server|auth|tls|socks5) ;;
            *) fail "Hysteria2-профиль содержит ключ '$_h2key', который meow-конвертер пока не поддерживает" ;;
        esac
    done
    _h2srv=$(sed -n 's/^server:[[:space:]]*//p' "$_h2src" | head -n 1 | tr -d '\r')
    _h2srv=$(yaml_unquote "$_h2srv")
    case "$_h2srv" in
        *:*) ;;
        *) fail "Hysteria2-профиль без server: host:port" ;;
    esac
    _h2host=${_h2srv%:*}
    _h2port=${_h2srv##*:}
    case "$_h2host" in \[*\]) _h2host=${_h2host#\[}; _h2host=${_h2host%\]} ;; esac
    case "$_h2port" in ''|*[!0-9]*) fail "некорректный порт Hysteria2 '$_h2port'" ;; esac
    _h2auth=$(sed -n 's/^auth:[[:space:]]*//p' "$_h2src" | head -n 1 | tr -d '\r')
    _h2auth=$(yaml_unquote "$_h2auth")
    [ -n "$_h2auth" ] || fail "Hysteria2-профиль без auth"
    _h2sni=$(sed -n 's/^[[:space:]]*sni:[[:space:]]*//p' "$_h2src" | head -n 1 | tr -d '\r')
    _h2sni=$(yaml_unquote "$_h2sni")
    _h2insecure=$(sed -n 's/^[[:space:]]*insecure:[[:space:]]*//p' "$_h2src" | head -n 1 | tr -d '\r')
    case "$_h2insecure" in true|True|TRUE) _h2insecure=true ;; *) _h2insecure=false ;; esac
    [ -n "$_h2host" ] || fail "пустой server в Hysteria2-профиле"
    printf '# generated by Enodia meow-convert.sh from a Hysteria2 profile\n'
    printf "mode: rule\nlog-level: warning\nbind-address: '127.0.0.1'\n"
    printf 'socks-port: %s\nmax-connections: 1024\ntcp-idle-timeout: 300\n' "$PORT"
    printf 'proxies:\n  - name: "proxy"\n    type: hysteria2\n'
    printf '    server: '; yq "$_h2host"
    printf '    port: %s\n' "$_h2port"
    printf '    password: '; yq "$_h2auth"
    if [ -n "$_h2sni" ]; then
        printf '    sni: '; yq "$_h2sni"
    fi
    printf '    skip-cert-verify: %s\n' "$_h2insecure"
    printf '    udp: true\nrules:\n  - MATCH,proxy\n'
}

case "${1:-}" in
    xray)
        [ "$#" -ge 3 ] || fail "usage: meow-convert.sh xray <xray.json> <out.yaml> [port]"
        convert_xray "$2" "$3" "${4:-10808}"
        ;;
    check)
        [ "$#" -ge 2 ] || fail "usage: meow-convert.sh check <xray.json>"
        _out=/tmp/enodia-meow-check.$$.yaml
        TMP=$_out
        ( umask 077; SRC=$2; PORT=10808; need_jf; render_xray ) > "$_out" 2>"${_out}.err" || {
            _err=$(cat "${_out}.err" 2>/dev/null)
            rm -f "${_out}.err" 2>/dev/null
            fail "${_err:-профиль не подходит для meow}"
        }
        rm -f "${_out}.err" 2>/dev/null
        rm -f "$_out"; TMP=
        ;;
    hy2)
        [ "$#" -ge 3 ] || fail "usage: meow-convert.sh hy2 <hysteria2.yaml> <out.yaml> [port]"
        PORT=${4:-10808}
        port_ok "$PORT" || fail "некорректный SOCKS-порт '$PORT'"
        TMP="${3}.tmp.$$"
        ( umask 077; convert_hy2 "$2" ) > "$TMP" || { rm -f "$TMP" 2>/dev/null; TMP=; fail "не удалось преобразовать Hysteria2-профиль"; }
        chmod 600 "$TMP" 2>/dev/null
        mv -f "$TMP" "$3" || { TMP=; fail "не удалось записать $3"; }
        TMP=
        ;;
    link)
        [ "$#" -ge 3 ] || fail "usage: meow-convert.sh link <vless://...> <out.yaml> [port]"
        PORT=${4:-10808}
        port_ok "$PORT" || fail "некорректный SOCKS-порт '$PORT'"
        TMP="${3}.tmp.$$"
        ( umask 077; emit_link_proxy "$2" ) > "$TMP" || fail "не удалось преобразовать ссылку"
        chmod 600 "$TMP" 2>/dev/null
        mv -f "$TMP" "$3" || fail "не удалось записать $3"
        TMP=
        ;;
    subscription)
        [ "$#" -ge 3 ] || fail "usage: meow-convert.sh subscription <links-file> <out-dir> [prefix] [port]"
        in=$2; outdir=$3; prefix=${4:-sub}; PORT=${5:-10808}
        [ -s "$in" ] || fail "нет файла подписки: $in"
        mkdir -p "$outdir" || fail "не удалось создать $outdir"
        tmpin="${in}.meow-links.$$"
        TMP=$tmpin
        if grep -q 'vless://' "$in" 2>/dev/null; then
            grep -o 'vless://[^[:space:]"<>]*' "$in" > "$tmpin" || :
        else
            tr -d '\r\n ' < "$in" | base64 -d > "$tmpin" 2>/dev/null || fail "подписка не содержит vless:// и не декодируется из base64"
        fi
        _n=0
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            case "$line" in vless://*) ;; *) continue ;; esac
            _n=$((_n + 1))
            _dst="$outdir/$prefix-$_n.yaml"
            TMP="${_dst}.tmp.$$"
            if ( umask 077; PORT=$PORT; emit_link_proxy "$line" ) > "$TMP"; then
                chmod 600 "$TMP" 2>/dev/null
                mv -f "$TMP" "$_dst" || fail "не удалось записать $_dst"
                TMP=
            else
                rm -f "$TMP" 2>/dev/null; TMP=
            fi
        done < "$tmpin"
        rm -f "$tmpin"; TMP=
        [ "$_n" -gt 0 ] || fail "в подписке не найдено vless:// ссылок"
        ;;
    *) fail "usage: meow-convert.sh xray|hy2|check|link|subscription ..." ;;
esac
