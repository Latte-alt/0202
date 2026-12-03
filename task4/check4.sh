#!/bin/bash
set -uo pipefail
if (( EUID != 0 )); then echo 'Запусти под root.' >&2; exit 2; fi

role=$(hostname -s | tr A-Z a-z)
failed=0
check() {
  local title=$1
  shift
  if "$@"; then
    printf '[OK] %s\n' "$title"
  else
    printf '[FAIL] %s\n' "$title" >&2
    failed=1
  fi
}

audit_acl() {
  local path=/opt/audit_data acl groups
  [[ $(stat -c '%G:%a' "$path") == audit_team:2770 ]] || return 1
  groups=$(id -nG auditor1) || return 1
  [[ " $groups " == *' audit_team '* ]] || return 1
  acl=$(getfacl -cp "$path") || return 1
  printf '%s\n' "$acl"
  grep -Fxq 'group::rwx' <<< "$acl" &&
    grep -Fxq 'other::---' <<< "$acl" &&
    grep -Fxq 'default:group::rwx' <<< "$acl" &&
    grep -Fxq 'default:other::---' <<< "$acl" &&
    ! grep -Eq '^(default:)?(user|group):[^:]+' <<< "$acl"
}

disk_script() (
  local monitor=/usr/local/bin/check_disk.sh sample
  [[ -x $monitor ]] || return 1
  sample=$(mktemp -d) || return 1
  trap 'rm -rf -- "$sample"' EXIT
  sed "s|/var/log/disk_alert.log|$sample/alert.log|g" "$monitor" > "$sample/check.sh" || return 1
  cat > "$sample/df" <<'EOF' || return 1
#!/bin/bash
[[ $* == '-P /var' ]] || exit 1
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/test 100 %s 0 %s%% /var\n' "$TEST_USAGE" "$TEST_USAGE"
EOF
  chmod +x "$sample/df" || return 1
  PATH="$sample:$PATH" TEST_USAGE=80 bash "$sample/check.sh" || return 1
  [[ ! -s $sample/alert.log ]] || return 1
  PATH="$sample:$PATH" TEST_USAGE=81 bash "$sample/check.sh" || return 1
  PATH="$sample:$PATH" TEST_USAGE=81 bash "$sample/check.sh" || return 1
  [[ $(grep -Ec '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]+ ALERT: /var is over 80%$' "$sample/alert.log") == 2 ]]
)

disk_timer() {
  systemctl is-enabled check_disk.timer &&
    systemctl is-active check_disk.timer &&
    systemctl show check_disk.timer -p TimersCalendar --value | grep -Fq '*:00/5:00' &&
    systemctl show check_disk.service -p ExecStart --value | grep -Fq 'path=/usr/local/bin/check_disk.sh'
}

login_limits() {
  su -s /bin/bash - auditor1 -c '
    soft=$(ulimit -Sn); hard=$(ulimit -Hn)
    printf "nofile: soft=%s hard=%s\n" "$soft" "$hard"
    [[ $soft == 1024 && $hard == 2048 ]]
  '
}

receiver_config() {
  systemctl is-active systemd-journal-remote.socket &&
    systemctl show systemd-journal-remote.socket -p Listen --value | grep -Eq ':19532([[:space:]]|$)' &&
    systemctl show systemd-journal-remote.service -p ExecStart --value | grep -Fq -- '--output=/var/log/remote_journals/' &&
    [[ -d /var/log/remote_journals ]]
}

case "$role" in
  hq-srv)
    check '1. Группа, наследование и ACL' audit_acl
    check '2. Проверка /var при 80% и 81%, дописывание в журнал' disk_script
    check '3. Таймер и команда запуска' disk_timer
    check '4. Лимиты при входе auditor1' login_limits
    check '6. Сокет и каталог приёмника журналов' receiver_config
    ;;
  hq-cli)
    host=${HQ_SRV:-hq-srv.au-team.irpo}
    upload_config() {
      systemctl is-active systemd-journal-upload.service &&
        grep -Fx "URL=http://$host:19532" /etc/systemd/journal-upload.conf.d/90-demo4.conf
    }
    check '5. Служба отправки и URL HQ-SRV' upload_config
    tmp=$(mktemp -d) || exit 2
    sshcmd=(ssh -o ConnectTimeout=8 -o ControlMaster=auto -o ControlPersist=90 -o "ControlPath=$tmp/ssh" -p "${SSH_PORT:-2027}" "sshuser@$host")
    trap '"${sshcmd[@]}" -O exit >/dev/null 2>&1 || :; rm -rf -- "$tmp"' EXIT
    check 'Проверки HQ-SRV' "${sshcmd[@]}" 'sudo -n bash -s' < "$0"
    if [[ -S $tmp/ssh ]]; then
      journal_transfer() {
        local marker attempt
        marker="demo4-check-$(cat /proc/sys/kernel/random/uuid)" || return 1
        logger -t demo4-check -- "$marker" || return 1
        for ((attempt=0; attempt<15; attempt++)); do
          if "${sshcmd[@]}" 'sudo -n journalctl -D /var/log/remote_journals -t demo4-check -n 100 -o cat --no-pager' 2>"$tmp/journal.err" |
              grep -Fx "$marker"; then return 0; fi
          sleep 2
        done
        cat "$tmp/journal.err" >&2
        echo 'Контрольная запись не появилась на HQ-SRV за 30 секунд.' >&2
        return 1
      }
      check '5–6. Новый журнал HQ-CLI появился на HQ-SRV' journal_transfer
    else
      echo '[FAIL] Передача журнала не проверена: нет SSH-соединения с HQ-SRV.' >&2
      failed=1
    fi
    ;;
  *) echo 'Запусти на HQ-CLI или HQ-SRV.' >&2; exit 2 ;;
esac
exit "$failed"
