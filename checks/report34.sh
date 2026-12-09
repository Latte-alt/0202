#!/usr/bin/env bash
# Единый скрипт для сбора скриншотов Заданий 3 и 4 по кадрам.
# Запуск на любой машине:
#   bash <(curl -fsSL https://raw.githubusercontent.com/Latte-alt/0202/main/checks/report34.sh)
set -u

usage() {
    cat <<'EOF'
Запуск: bash report34.sh [isp|br-srv|hq-srv|hq-cli|hq-cli-user]
Без аргумента машина определяется автоматически по hostname.
Если запустить на HQ-CLI под доменным пользователем (не root), откроется кадр hq-cli-user.
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    ""|isp|br-srv|hq-srv|hq-cli|hq-cli-user) ;;
    *) usage >&2; exit 2 ;;
esac

short_host=$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')
role=${1:-$short_host}
if [[ -z ${1:-} && $role == hq-cli && $EUID != 0 ]]; then
    role=hq-cli-user
fi

case "$role" in
    isp|br-srv|hq-srv|hq-cli)
        if (( EUID != 0 )); then
            printf 'Запусти от root (su -), затем повтори команду.\n' >&2
            exit 2
        fi
        ;;
    hq-cli-user)
        if (( EUID == 0 )); then
            printf 'Войди на HQ-CLI под импортированным доменным пользователем (не root).\n' >&2
            exit 2
        fi
        ;;
    *)
        printf 'Неизвестная роль "%s". Укажи явно: isp | br-srv | hq-srv | hq-cli | hq-cli-user\n' "$role" >&2
        exit 2
        ;;
esac

if ! { exec 3</dev/tty; } 2>/dev/null; then
    printf 'Нужен интерактивный терминал.\n' >&2
    exit 2
fi

account=$(id -un)
prompt_sign='$'
(( EUID == 0 )) && prompt_sign='#'
trap 'exit 130' INT

new_frame() {
    if [[ -t 1 && ${TERM:-dumb} != dumb ]]; then
        printf '\033[2J\033[H'
    else
        printf '\n========================================\n'
    fi
}

run_cmd() {
    local cmd=$1
    printf '[%s@%s ~]%s %s\n' "$account" "$short_host" "$prompt_sign" "$cmd"
    bash -c "$cmd" <&3 || true
    printf '\n'
}

pause_frame() {
    local num=$1 total=$2 title=$3 ans
    printf '\033[1;33m[Кадр %s/%s: %s | Enter — дальше, q — выход]\033[0m ' "$num" "$total" "$title"
    IFS= read -rs ans <&3 || exit 0
    printf '\n'
    case "$ans" in q|Q) exit 0 ;; esac
}

case "$role" in
    isp)
        new_frame
        run_cmd "systemctl is-active nginx"
        run_cmd "grep -E 'server_name|proxy_pass|auth_basic|ssl_certificate|ssl_ciphers' /etc/nginx/sites-enabled.d/demo3.conf"
        pause_frame 1 2 "3.2-3.3 Прокси nginx и Basic-auth"

        ca=$(awk '$1=="ssl_certificate"{sub(/;$/,"",$2);print $2;exit}' /etc/nginx/sites-enabled.d/demo3.conf 2>/dev/null || true)
        ca=${ca:+${ca%/*}/ca.crt}
        [ -s "${ca:-}" ] || ca=/etc/nginx/ssl/ca.crt
        ip_web=${ISP_BR:-172.16.2.1}
        ip_docker=${ISP_HQ:-172.16.1.1}

        new_frame
        run_cmd "openssl s_client -engine gost -connect $ip_web:443 -servername web.au-team.irpo -tls1_2 -cipher GOST2012-GOST8912-GOST8912 -CAfile $ca -brief </dev/null 2>&1"
        run_cmd "printf 'GET / HTTP/1.0\r\nHost: web.au-team.irpo\r\n\r\n' | timeout 8 openssl s_client -engine gost -connect $ip_web:443 -servername web.au-team.irpo -tls1_2 -CAfile $ca -quiet 2>/dev/null | head -n 1"
        run_cmd "printf 'GET / HTTP/1.0\r\nHost: docker.au-team.irpo\r\n\r\n' | timeout 8 openssl s_client -engine gost -connect $ip_docker:443 -servername docker.au-team.irpo -tls1_2 -CAfile $ca -quiet 2>/dev/null | head -n 1"
        pause_frame 2 2 "3.4 Проверка HTTPS по ГОСТ"
        ;;

    br-srv)
        new_frame
        run_cmd "head -n 10 /root/demo3-import/users.csv"
        run_cmd "samba-tool user list | sort"
        pause_frame 1 2 "3.1 Импорт пользователей CSV в Samba"

        new_frame
        run_cmd "ls -la /etc/ansible /etc/ansible/PC-INFO"
        run_cmd "head -n 25 /etc/ansible/PC-INFO/*.yml"
        pause_frame 2 2 "3.7 Инвентаризация Ansible PC-INFO"
        ;;

    hq-cli)
        new_frame
        run_cmd "ls -l /etc/pki/ca-trust/source/anchors/au-team-demo3*.crt"
        if [ -x /opt/cprocsp/bin/amd64/certmgr ]; then
            run_cmd "/opt/cprocsp/bin/amd64/certmgr -list -store mRoot | grep -E 'Subject|Issuer|Not valid' | head -n 15"
        fi
        pause_frame 1 4 "3.4 Доверие CA и КриптоПро"

        new_frame
        run_cmd "lpstat -d"
        run_cmd "printf 'Test PDF print from HQ-CLI\n' | lp"
        pause_frame 2 4 "3.6 Принтер PDF по умолчанию и печать"

        new_frame
        run_cmd "systemctl is-active bacula-sd"
        run_cmd "ls -lh /backup/"
        run_cmd "lsattr /backup/.protected/irpo-*"
        pause_frame 3 4 "3.9 Bacula Storage и защита томов"

        jconf=/etc/systemd/journal-upload.conf
        if ! grep -Eq '^[[:space:]]*URL=' "$jconf" 2>/dev/null && [ -f /etc/systemd/journal-upload.conf.d/90-demo4.conf ]; then
            jconf=/etc/systemd/journal-upload.conf.d/90-demo4.conf
        fi
        new_frame
        run_cmd "grep -Ev '^[[:space:]]*(#|$)' $jconf"
        run_cmd "systemctl status systemd-journal-upload --no-pager -n 5"
        run_cmd "logger -t demo4-report 'test from HQ-CLI'"
        pause_frame 4 4 "4.5 Отправка журналов systemd-journal-upload"
        ;;

    hq-cli-user)
        new_frame
        run_cmd "whoami"
        run_cmd "id"
        pause_frame 1 1 "3.1 Вход доменного пользователя"
        printf 'Теперь открой Яндекс Браузер на HQ-CLI:\n'
        printf '  1) https://web.au-team.irpo/ (войди под WEB)\n'
        printf '  2) https://docker.au-team.irpo/\n'
        printf 'Сними оба окна с адресной строкой и без предупреждений о сертификате.\n'
        ;;

    hq-srv)
        new_frame
        run_cmd "openssl x509 -in /root/demo3-ca-gost/web.au-team.irpo.crt -noout -subject -issuer -dates"
        run_cmd "openssl verify -engine gost -CAfile /root/demo3-ca-gost/ca.crt /root/demo3-ca-gost/web.au-team.irpo.crt"
        run_cmd "openssl x509 -in /root/demo3-ca-gost/docker.au-team.irpo.crt -noout -subject -issuer -dates"
        run_cmd "openssl verify -engine gost -CAfile /root/demo3-ca-gost/ca.crt /root/demo3-ca-gost/docker.au-team.irpo.crt"
        pause_frame 1 9 "3.4 ГОСТ CA и сертификаты на 30 дней"

        unit=atop.service
        if ! systemctl is-active -q atop.service && systemctl is-active -q atop-demo3.service; then
            unit=atop-demo3.service
        fi
        acfg=""
        for f in /etc/sysconfig/atop /etc/default/atop; do
            [ -f "$f" ] && { acfg=$f; break; }
        done
        new_frame
        run_cmd "systemctl status $unit --no-pager -n 5"
        [ -n "$acfg" ] && run_cmd "grep -E '^(LOG)?INTERVAL=' $acfg"
        run_cmd "ls -lh /var/log/atop/"
        pause_frame 2 9 "3.5 Мониторинг atop (420 с)"

        new_frame
        run_cmd "systemctl is-active cups"
        run_cmd "lpstat -v"
        run_cmd "lpstat -W completed -o PDF | tail -n 5"
        pause_frame 3 9 "3.6 Принт-сервер CUPS"

        new_frame
        run_cmd "systemctl is-active fail2ban"
        run_cmd "fail2ban-client status sshd"
        run_cmd "fail2ban-client get sshd maxretry"
        run_cmd "fail2ban-client get sshd bantime"
        pause_frame 4 9 "3.8 Защита SSH fail2ban"

        rest=$(ls -1dt /var/tmp/irpo-restore.*/etc/hosts 2>/dev/null | head -n 1 || true)
        new_frame
        run_cmd "systemctl is-active bacula-dir bacula-fd"
        run_cmd "printf '.jobs\nlist jobs\nquit\n' | bconsole -c /etc/bacula/demo3/irpoadmin.conf"
        if [ -n "$rest" ]; then
            run_cmd "ls -l $rest && cmp -s /etc/hosts $rest && echo 'OK: /etc/hosts совпадает'"
        else
            run_cmd "ls -la /var/tmp/irpo-restore.*"
        fi
        pause_frame 5 9 "3.9 Bacula Director, irpoadmin и восстановление"

        new_frame
        run_cmd "id auditor1"
        run_cmd "stat -c '%A %a %U:%G %n' /opt/audit_data"
        run_cmd "getfacl /opt/audit_data"
        pause_frame 6 9 "4.1 Группа audit_team, auditor1 и ACL"

        new_frame
        run_cmd "cat /usr/local/bin/check_disk.sh"
        run_cmd "systemctl status check_disk.timer --no-pager -n 3"
        run_cmd "systemctl list-timers check_disk.timer --no-pager"
        pause_frame 7 9 "4.2-4.3 Скрипт check_disk.sh и таймер"

        new_frame
        run_cmd "cat /etc/security/limits.d/90-auditor1.conf"
        run_cmd "su -s /bin/bash - auditor1 -c 'echo \"soft=\$(ulimit -Sn) hard=\$(ulimit -Hn)\"'"
        pause_frame 8 9 "4.4 Лимиты auditor1 (1024/2048)"

        new_frame
        run_cmd "systemctl status systemd-journal-remote.socket --no-pager -n 3"
        run_cmd "ls -la /var/log/remote_journals/"
        run_cmd "journalctl -D /var/log/remote_journals -t demo4-report --no-pager -n 5"
        pause_frame 9 9 "4.6 Приём журналов systemd-journal-remote"
        ;;
esac

printf '\nГотово: все кадры для %s показаны.\n' "$role"
