#!/bin/bash
# ALT Linux 11.1, demo0202, task 3. Usage: bash demo3.sh <role> <step>
set -Eeuo pipefail
umask 077
DOMAIN=${DOMAIN:-au-team.irpo}
PASS=${PASS:-P@ssw0rd}
ISO=${ISO:-/mnt/add}
HQ_RTR_WAN=${HQ_RTR_WAN:-172.16.1.2}
BR_RTR_WAN=${BR_RTR_WAN:-172.16.2.2}
ISP_HQ=${ISP_HQ:-172.16.1.1}
ISP_BR=${ISP_BR:-172.16.2.1}
HQ_SRV=${T3_HQ_SRV:-${T2_HQ_SRV:-192.168.0.2}}
BR_SRV=${T3_BR_SRV:-${T2_BR_SRV:-192.168.4.2}}
HQ_CLI=${T3_HQ_CLI:-${T2_HQ_CLI:-192.168.1.4}}
SSH_PORT=${SSH_PORT:-2027}
SSH_USER=${SSH_USER:-sshuser}
CA=/root/demo3-ca
TLS=/etc/nginx/demo3-tls
WEB=web.$DOMAIN
DOCKER=docker.$DOMAIN
STATE=/var/lib/demo3
QUEUE=${QUEUE:-PDF}
APT_DONE=0
OK=0; FAIL=0
log() { printf '\033[1;32m[+] %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*" >&2; }
die() { warn "$*"; exit 1; }
trap 'rc=$?; printf "[FAIL] %s: line %s, exit %s, command: %s\n" "${FUNCNAME[0]:-main}" "$LINENO" "$rc" "$BASH_COMMAND" >&2; exit "$rc"' ERR
pkg() { if (( APT_DONE == 0 )); then apt-get update </dev/null; APT_DONE=1; fi; apt-get install -y "$@" </dev/null; }
need() { command -v "$1" >/dev/null || pkg "${@:2}"; }
resolve() { getent ahostsv4 "$1.$DOMAIN" | awk '$1 !~ /^127\./ && !seen++ {print $1}' || :; }
plan() {
  local v
  if [[ -z ${T3_HQ_SRV:-${T2_HQ_SRV:-}} ]]; then v=$(resolve hq-srv); HQ_SRV=${v:-$HQ_SRV}; fi
  if [[ -z ${T3_BR_SRV:-${T2_BR_SRV:-}} ]]; then v=$(resolve br-srv); BR_SRV=${v:-$BR_SRV}; fi
  if [[ -z ${T3_HQ_CLI:-${T2_HQ_CLI:-}} ]]; then v=$(resolve hq-cli); HQ_CLI=${v:-$HQ_CLI}; fi
  log "HQ-SRV=$HQ_SRV BR-SRV=$BR_SRV HQ-CLI=$HQ_CLI; HQ-RTR=$HQ_RTR_WAN BR-RTR=$BR_RTR_WAN"
}
chk() { local desc=$1; shift; if "$@" >/dev/null 2>&1; then printf '[OK] %s\n' "$desc"; OK=$((OK+1)); else printf '[FAIL] %s\n' "$desc"; FAIL=$((FAIL+1)); fi; }
summary() { printf '\nOK=%s FAIL=%s\n' "$OK" "$FAIL"; (( FAIL == 0 )); }
firstfile() { find "$1" -maxdepth 5 -type f -iname "$2" -print -quit; }
mount_iso() {
  local d
  mkdir -p "$ISO"
  if mountpoint -q "$ISO" || [[ -f $ISO/import.sh || -d $ISO/playbook ]]; then return; fi
  for d in /dev/sr0 /dev/sr1 /dev/sr2; do
    [[ -b $d ]] || continue
    mount -o ro "$d" "$ISO" 2>/dev/null || continue
    if [[ -f $ISO/import.sh || -d $ISO/playbook ]]; then return; fi
    umount "$ISO"
  done
  die 'Additional.iso not found. Attach ISO or set ISO=/path.'
}
# 1. Use the exact supplied script and CSV. Do not guess CSV fields/passwords.
br_srv_import() {
  mount_iso
  local s c d hash
  s=$(firstfile "$ISO" import.sh); c=$(firstfile "$ISO" users.csv)
  [[ -n $s && -n $c ]] || die 'import.sh / users.csv missing'
  command -v samba-tool >/dev/null || die 'Samba DC must already be configured on BR-SRV'
  hash=$(sha256sum "$s" "$c" | sha256sum | cut -d' ' -f1)
  if [[ -f $STATE/import.sha && $(cat "$STATE/import.sha") == "$hash" && ${FORCE_IMPORT:-0} != 1 ]]; then
    d=/root/demo3-import
    if [[ -s $c && -z $(tail -c 1 "$c") ]]; then return; fi
    if [[ -f $STATE/import-eol.sha && $(cat "$STATE/import-eol.sha") == "$hash" ]]; then return; fi
    if bash -n "$d/import.sh" 2>/dev/null; then
      ( work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; cd "$work"
        cp "$d/import.sh" .
        { head -n 1 "$c"; tail -n 1 "$c"; printf '\n'; } > users.csv
        if [[ ${IMPORT_MODE:-arg} == noarg ]]; then bash ./import.sh; else bash ./import.sh "$PWD/users.csv"; fi
      ) > "$d/import-eol.log" 2>&1 || die "See $d/import-eol.log"
    fi
    echo "$hash" > "$STATE/import-eol.sha"
    return
  fi
  d=/root/demo3-import; install -d -m 700 "$d" "$STATE"
  install -m 700 "$s" "$d/import.sh"; install -m 600 "$c" "$d/users.csv"
  if [[ -s $d/users.csv && -n $(tail -c 1 "$d/users.csv") ]]; then printf '\n' >> "$d/users.csv"; fi
  # Normalize Windows text formatting only in the working copy.
  LC_ALL=C sed -i '1s/^\xEF\xBB\xBF//; s/\r$//' "$d/import.sh"
  if bash -n "$d/import.sh" 2>"$d/syntax.log"; then
    (cd "$d"; if [[ ${IMPORT_MODE:-arg} == noarg ]]; then bash ./import.sh; else bash ./import.sh "$d/users.csv"; fi) > "$d/import.log" 2>&1 || die "Import failed: see $d/import.log"
  else
    warn 'В import.sh ошибка синтаксиса. Импорт по заголовкам users.csv.'
    python3 - "$d/users.csv" "$d/created-$hash.txt" <<'PY'
import csv
from pathlib import Path
import subprocess
import sys

aliases = {
    "login": "login username samaccountname userlogin логин имяпользователя",
    "password": "password passwd pass пароль",
    "given-name": "givenname firstname имя",
    "surname": "surname lastname familyname фамилия",
    "initials": "initials инициалы",
    "mail-address": "mail email emailaddress почта",
    "department": "department отдел подразделение",
    "job-title": "title jobtitle должность",
    "company": "company компания",
    "description": "description описание",
    "telephone-number": "telephonenumber phone телефон",
}
fields = {alias: field for field, names in aliases.items() for alias in names.split()}
def stop(message):
    sys.exit("Импорт CSV: " + message)

with open(sys.argv[1], encoding="utf-8-sig", newline="") as source:
    header = source.readline()
    source.seek(0)
    dialect = csv.Sniffer().sniff(header, delimiters=",;\t")
    reader = csv.reader(source, dialect)
    columns = []
    for name in next(reader):
        key = "".join(c for c in name.casefold() if c.isalnum())
        if key not in fields:
            stop("неизвестный заголовок: " + name)
        columns.append(fields[key])
    if len(columns) != len(set(columns)) or not {"login", "password"} <= set(columns):
        stop("нужны отдельные однозначные колонки логина и пароля")
    users = {}
    for row in reader:
        if not any(row):
            continue
        if len(row) != len(columns):
            stop(f"строка {reader.line_num}: неверное число полей")
        data = dict(zip(columns, row))
        login = data.pop("login").strip()
        password = data.pop("password")
        if not login or login.startswith("-") or not password or login.casefold() in users:
            stop(f"строка {reader.line_num}: проверь логин и пароль")
        users[login.casefold()] = (login, password, data)
if not users:
    stop("файл пуст")
existing = subprocess.check_output(["samba-tool", "user", "list"], text=True).casefold().splitlines()
progress = Path(sys.argv[2])
completed = set(progress.read_text().splitlines()) if progress.exists() else set()
conflicts = set(users).intersection(existing).difference(completed)
if conflicts:
    stop("в домене уже есть логины из CSV: " + ", ".join(sorted(conflicts)))
for login, password, data in users.values():
    if login.casefold() in completed and login.casefold() in existing:
        continue
    options = [f"--{key}={value}" for key, value in data.items() if value]
    result = subprocess.run(["samba-tool", "user", "create", *options, "--", login, password])
    if result.returncode:
        stop("ошибка создания " + login)
    with progress.open("a") as log:
        print(login.casefold(), file=log)
print(f"Обработано пользователей: {len(users)}")
PY
  fi
  samba-tool user list
  printf '%s\n' "$hash" > "$STATE/import.sha"
  warn 'Verify that imported CSV accounts have correct attributes and can log in on HQ-CLI; script exit status alone is not proof.'
  echo "$hash" > "$STATE/import-eol.sha"
}
# 2/3. Reverse proxy via the port forwarding established in task 2.
nginx_site() {
  local f=/etc/nginx/sites-available.d/demo3.conf
  mkdir -p /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d
  if ! grep -q 'sites-enabled.d/' /etc/nginx/nginx.conf; then die 'Unexpected nginx layout. Check nginx.conf include directives.'; fi
  printf '%s\n' "$f"
}
proxy_body() {
  local target=$1 auth=$2
  if [[ $auth == yes ]]; then cat <<'NG'
        auth_basic "WEB";
        auth_basic_user_file /etc/nginx/demo3.htpasswd;
        proxy_set_header Authorization "";
NG
  fi
  cat <<NG
        proxy_pass http://$target;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
NG
}
write_proxy() {
  local mode=$1 f host target auth listen tmp old
  f=$(nginx_site) || return 1; tmp=$(mktemp); old=$(mktemp)
  [[ ! -f $f ]] || cp "$f" "$old"
  for host in "$WEB" "$DOCKER"; do
    if [[ $host == "$WEB" ]]; then target=${WEB_UPSTREAM:-$HQ_RTR_WAN:8080}; auth=yes; else target=${DOCKER_UPSTREAM:-$BR_RTR_WAN:8080}; auth=no; fi
    if [[ $mode == https ]]; then
      cat >> "$tmp" <<NG
server {
    listen 80;
    server_name $host;
    return 301 https://\$host\$request_uri;
}
NG
      listen='443 ssl'
    else listen=80; fi
    {
      printf 'server {\n    listen %s;\n    server_name %s;\n' "$listen" "$host"
      if [[ $mode == https ]]; then printf '    ssl_certificate %s/%s.crt;\n    ssl_certificate_key %s/%s.key;\n    ssl_protocols TLSv1.2 TLSv1.3;\n' "$TLS" "$host" "$TLS" "$host"; fi
      printf '    location / {\n'; proxy_body "$target" "$auth"; printf '    }\n}\n'
    } >> "$tmp"
  done
  install -m 644 "$tmp" "$f"; rm -f "$tmp"
  ln -sfn "$f" /etc/nginx/sites-enabled.d/demo3.conf
  if ! nginx -t; then
    if [[ -s $old ]]; then install -m 644 "$old" "$f"; else rm -f "$f" /etc/nginx/sites-enabled.d/demo3.conf; fi
    rm -f "$old"; die 'nginx config failed; previous site restored'
  fi
  rm -f "$old"
  systemctl enable --now nginx; systemctl reload nginx
}
isp_proxy() {
  need nginx nginx; need openssl openssl
  local group
  group=$(awk '$1=="user" {gsub(/;/,"",$2); if ($3 ~ /[^;]/) {gsub(/;/,"",$3); print $3} else print $2; exit}' /etc/nginx/nginx.conf)
  group=${group:-_nginx}; getent group "$group" >/dev/null || die "nginx group $group not found"
  local hashfile
  hashfile=$(mktemp /etc/nginx/demo3.htpasswd.XXXXXX)
  printf 'WEB:' > "$hashfile"
  printf '%s\n' "$PASS" | openssl passwd -6 -stdin >> "$hashfile"
  mv "$hashfile" /etc/nginx/demo3.htpasswd
  chown root:"$group" /etc/nginx/demo3.htpasswd; chmod 640 /etc/nginx/demo3.htpasswd
  if [[ -s $TLS/$WEB.crt && -s $TLS/$DOCKER.crt ]]; then write_proxy https; else write_proxy http; warn 'HTTP intermediate stage: do not send credentials until HTTPS enabled'; fi
}
# 4. Root CA on HQ-SRV. Two distinct leaf certs for nginx virtual web servers.
hq_srv_ca() {
  need openssl openssl
  local backup host authority
  if [[ -s $CA/ca.crt ]] && ! openssl verify -check_ss_sig -trusted "$CA/ca.crt" "$CA/ca.crt" >/dev/null 2>&1; then
    warn "Existing lab root fails verification. Archiving it before issuing a replacement."
    RESET_DEMO3_CA=1
  fi
  if [[ ${RESET_DEMO3_CA:-0} == 1 && -d $CA ]]; then
    backup=$(mktemp -d "${CA}.backup.XXXXXX")
    rmdir "$backup"
    mv "$CA" "$backup"
    warn "Previous CA archived at $backup; if already deployed, rerun ISP HTTPS and HQ-CLI trust."
  fi
  install -d -m 700 "$CA"
  # Explicit configuration: do not inherit distribution-specific certificate extensions.
  cat > "$CA/ca.cnf" <<'CONF'
[req]
distinguished_name=dn
prompt=no
[dn]
CN=AU-TEAM Root CA
[ca_ext]
basicConstraints=critical,CA:TRUE
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid:always
CONF
  if [[ ! -e $CA/ca.key && ! -e $CA/ca.crt ]]; then
    openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 -config "$CA/ca.cnf" -extensions ca_ext -keyout "$CA/ca.key" -out "$CA/ca.crt"
  fi
  [[ -s $CA/ca.key && -s $CA/ca.crt ]] || die 'CA key/cert incomplete; RESET_DEMO3_CA=1 archives and recreates CA when appropriate'
  chmod 600 "$CA/ca.key"
  openssl verify -check_ss_sig -trusted "$CA/ca.crt" "$CA/ca.crt"
  [[ $(openssl x509 -in "$CA/ca.crt" -pubkey -noout) == "$(openssl pkey -in "$CA/ca.key" -pubout)" ]] || die 'Root CA key/certificate mismatch'
  # Older lab CAs may lack a subject key identifier. Use issuer+serial in that case.
  authority='issuer:always'
  if openssl x509 -in "$CA/ca.crt" -noout -ext subjectKeyIdentifier | grep -q 'Subject Key Identifier'; then
    authority='keyid:always,issuer'
  fi
  for host in "$WEB" "$DOCKER"; do
    if [[ ! -s $CA/$host.key ]]; then openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$CA/$host.key"; fi
    chmod 600 "$CA/$host.key"
    if [[ -s $CA/$host.crt ]] && openssl verify -purpose sslserver -CAfile "$CA/ca.crt" -verify_hostname "$host" "$CA/$host.crt" >/dev/null 2>&1 && openssl x509 -in "$CA/$host.crt" -checkend 86400 -noout >/dev/null; then
      if [[ $(openssl x509 -in "$CA/$host.crt" -pubkey -noout) == "$(openssl pkey -in "$CA/$host.key" -pubout)" ]]; then continue; fi
    fi
    openssl req -new -config "$CA/ca.cnf" -key "$CA/$host.key" -subj "/CN=$host" -out "$CA/$host.csr"
    cat > "$CA/$host.ext" <<EXT
[server_ext]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectKeyIdentifier=hash
authorityKeyIdentifier=$authority
subjectAltName=DNS:$host
EXT
    openssl x509 -req -in "$CA/$host.csr" -CA "$CA/ca.crt" -CAkey "$CA/ca.key" -CAcreateserial -days 30 -sha256 -extfile "$CA/$host.ext" -extensions server_ext -out "$CA/$host.crt"
    openssl verify -purpose sslserver -CAfile "$CA/ca.crt" -verify_hostname "$host" "$CA/$host.crt"
  done
  log 'Root CA stays on HQ-SRV. Leaf certs valid 30 days; RSA/SHA256 (GOST is recommended, not mandatory).'
}
fetch_ca_file() {
  local host=$1 name=$2 dest=$3 tmp
  tmp=$(mktemp)
  # Use SSH key if installed; otherwise sshpass with lab credentials. Never disable host key checking.
  if [[ ${SSH_INTERACTIVE:-0} == 1 ]]; then
    ssh -n -o StrictHostKeyChecking=accept-new -o ConnectTimeout=8 -p "$SSH_PORT" "$SSH_USER@$host" "sudo -n cat '$CA/$name'" > "$tmp" || { rm -f "$tmp"; return 1; }
  else
    need sshpass sshpass
    SSHPASS="${SSH_PASSWORD:-$PASS}" sshpass -e ssh -n -o StrictHostKeyChecking=accept-new -o ConnectTimeout=8 -p "$SSH_PORT" "$SSH_USER@$host" "sudo -n cat '$CA/$name'" > "$tmp" || { rm -f "$tmp"; return 1; }
  fi
  [[ -s $tmp ]] || { rm -f "$tmp"; return 1; }
  install -m 600 "$tmp" "$dest"; rm -f "$tmp"
}
isp_https() (
  need openssl openssl; install -d -m 700 "$TLS"
  local host source=${CA_SSH_HOST:-$HQ_RTR_WAN} stage
  stage=$(mktemp -d "$TLS/.incoming.XXXXXX")
  trap "rm -rf -- $(printf '%q' "$stage")" EXIT
  fetch_ca_file "$source" ca.crt "$stage/ca.crt"
  for host in "$WEB" "$DOCKER"; do
    fetch_ca_file "$source" "$host.crt" "$stage/$host.crt"
    fetch_ca_file "$source" "$host.key" "$stage/$host.key"
    openssl verify -CAfile "$stage/ca.crt" -verify_hostname "$host" "$stage/$host.crt"
    [[ $(openssl x509 -in "$stage/$host.crt" -pubkey -noout) == "$(openssl pkey -in "$stage/$host.key" -pubout)" ]] || die 'Key mismatch'
  done
  for host in "$stage"/*; do mv -f "$host" "$TLS/"; done
  isp_proxy
)
hq_cli_trust() {
  need update-ca-trust ca-trust
  mkdir -p /etc/pki/ca-trust/source/anchors
  local dest=/etc/pki/ca-trust/source/anchors/au-team-demo3.crt
  fetch_ca_file "${CA_SSH_HOST:-$HQ_SRV}" ca.crt "$dest"
  chmod 644 "$dest"; update-ca-trust extract
  warn 'Restart browser; if it uses a separate NSS trust store, import the same root CA in browser settings.'
}
# 5. Configure standard atop.service with a 420-second interval and daily log file.
hq_srv_atop() {
  need atop atop
  local bin cfg found=0
  bin=$(command -v atop)
  mkdir -p /var/log/atop
  systemctl disable --now atop-demo3.service 2>/dev/null || :
  rm -f /etc/systemd/system/atop-demo3.service
  systemctl disable --now atop-rotate.timer 2>/dev/null || :
  for cfg in /etc/sysconfig/atop /etc/default/atop; do
    if [[ -f $cfg ]]; then
      found=1
      if grep -qE '^[[:space:]]*#?[[:space:]]*LOGINTERVAL=' "$cfg"; then
        sed -i -E 's/^[[:space:]]*#?[[:space:]]*LOGINTERVAL=.*/LOGINTERVAL=420/' "$cfg"
      elif grep -qE '^[[:space:]]*#?[[:space:]]*INTERVAL=' "$cfg"; then
        sed -i -E 's/^[[:space:]]*#?[[:space:]]*INTERVAL=.*/INTERVAL=420/' "$cfg"
      else
        printf 'LOGINTERVAL=420\n' >> "$cfg"
      fi
    fi
  done
  if (( found == 0 )); then
    mkdir -p /etc/sysconfig
    printf 'LOGINTERVAL=420\nLOGPATH=/var/log/atop\n' > /etc/sysconfig/atop
  fi
  if systemctl cat atop.service >/dev/null 2>&1; then
    mkdir -p /etc/systemd/system/atop.service.d
    cat > /etc/systemd/system/atop.service.d/demo3.conf <<UNIT
[Service]
Type=simple
ExecStartPre=
ExecStart=
ExecStart=/bin/sh -c 'exec $bin -a -w /var/log/atop/atop_\$(date +%%Y%%m%%d) 420'
Restart=on-failure
UNIT
  else
    cat > /etc/systemd/system/atop.service <<UNIT
[Unit]
Description=Atop advanced performance monitor
After=network.target

[Service]
Type=simple
ExecStart=/bin/sh -c 'exec $bin -a -w /var/log/atop/atop_\$(date +%%Y%%m%%d) 420'
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT
  fi
  systemctl daemon-reload
  systemctl enable --now atop.service
  systemctl restart atop.service
  sleep 2
  systemctl is-active --quiet atop.service
}
# 6. PDF printer shared across routed lab subnets.
hq_srv_cups() {
  pkg cups cups-pdf
  systemctl enable --now cups
  local model
  model=$(lpinfo -m | awk 'tolower($0) ~ /cups[- ]?pdf/ && !found++ {print $1}')
  [[ -n $model ]] || die 'CUPS-PDF driver not found: lpinfo -m'
  lpadmin -p "$QUEUE" -E -v cups-pdf:/ -m "$model" -o printer-is-shared=true
  cupsctl --share-printers --remote-any
  systemctl restart cups
  lpstat -v "$QUEUE"
}
hq_cli_cups() {
  pkg cups; systemctl enable --now cups
  local uri="ipp://$HQ_SRV:631/printers/$QUEUE"
  lpadmin -p "$QUEUE" -E -v "$uri" -m everywhere || lpadmin -p "$QUEUE" -E -v "$uri" -m raw
  lpadmin -d "$QUEUE"; lpstat -d
}
# 7. Preserve the original playbook, execute against the task 2 inventory.
br_srv_ansible() {
  mount_iso; need ansible-playbook ansible
  local src dest f
  local -a files
  [[ -s /etc/ansible/hosts ]] || die 'Task 2 Ansible inventory missing'
  [[ -d $ISO/playbook ]] || die 'playbook directory missing in ISO'
  mapfile -t files < <(find "$ISO/playbook" -maxdepth 2 -type f \( -iname '*.yml' -o -iname '*.yaml' \) | sort)
  if [[ -n ${PLAYBOOK:-} ]]; then src=$PLAYBOOK; elif (( ${#files[@]} == 1 )); then src=${files[0]}; else printf '%s\n' "${files[@]}"; die 'Set PLAYBOOK=/mnt/add/playbook/filename.yml'; fi
  [[ -f $src ]] || die 'Playbook not found'
  dest=/etc/ansible/$(basename "$src")
  mkdir -p /etc/ansible/PC-INFO; chmod 700 /etc/ansible/PC-INFO
  install -m 600 "$src" "$dest"
  local srv cli
  srv=$(inventory_target hq-srv "$HQ_SRV"); cli=$(inventory_target hq-cli "$HQ_CLI")
  (cd /etc/ansible; ansible-playbook -i hosts "$dest" --syntax-check; ansible "$srv,$cli" -i hosts -m ping; ansible-playbook -i hosts "$dest" --limit "$srv,$cli")
  find /etc/ansible/PC-INFO -maxdepth 1 -type f -name '*.yml' -print
  for f in hq-srv hq-cli; do
    find /etc/ansible/PC-INFO -maxdepth 1 -type f \( -iname "$f.yml" -o -iname "$f.$DOMAIN.yml" \) | grep -q . || die "Expected report for $f missing; inspect supplied playbook"
  done
}
# 8. Fail2ban: keep existing SSH configuration and derive actual listening port(s).
hq_srv_fail2ban() {
  pkg fail2ban
  local ports; ports=$(sshd -T | awk '$1=="port" {print $2}' | paste -sd, -)
  [[ -n $ports ]] || die 'Cannot determine SSH port'
  mkdir -p /etc/fail2ban/jail.d
  if ! python3 -c 'import systemd.journal' >/dev/null 2>&1; then pkg python3-module-systemd; fi
  cat > /etc/fail2ban/jail.d/99-demo3.local <<JAIL
[sshd]
enabled = true
port = $ports
backend = systemd
maxretry = 3
bantime = 60
findtime = 600
JAIL
  fail2ban-client -t; systemctl enable --now fail2ban; systemctl restart fail2ban
  local attempt
  for attempt in {1..10}; do
    if fail2ban-client status sshd; then return 0; fi
    sleep 1
  done
  die "sshd jail unavailable: journalctl -u fail2ban -n 30"
}
# Reports/checks never change service configuration. Manual checks are not counted as OK.
http_code() { local want=$1; shift; [[ $(curl --max-time 12 -sS -o /dev/null -w '%{http_code}' "$@") == "$want" ]]; }
http_good() { local code; code=$(curl -L --proto-redir =https --max-time 12 -sS -o /dev/null -w '%{http_code}' "$@"); [[ $code == 2* ]]; }
isp_check() {
  chk 'nginx active' systemctl is-active --quiet nginx
  chk 'nginx configuration valid' nginx -t
  if [[ -s $TLS/ca.crt ]]; then
    chk 'WEB without credentials -> HTTPS 401' http_code 401 --cacert "$TLS/ca.crt" --resolve "$WEB:443:$ISP_BR" "https://$WEB/"
    chk 'WEB authorized (HTTPS, CA and hostname verified)' http_good --cacert "$TLS/ca.crt" --resolve "$WEB:443:$ISP_BR" -u "WEB:$PASS" "https://$WEB/"
    chk 'Docker available (HTTPS, CA and hostname verified)' http_good --cacert "$TLS/ca.crt" --resolve "$DOCKER:443:$ISP_HQ" "https://$DOCKER/"
    chk 'HTTP redirects to HTTPS' http_code 301 --resolve "$WEB:80:$ISP_BR" "http://$WEB/"
  else
    chk 'WEB HTTP authentication challenge' http_code 401 --resolve "$WEB:80:$ISP_BR" "http://$WEB/"
    chk 'Docker HTTP available' http_good --resolve "$DOCKER:80:$ISP_HQ" "http://$DOCKER/"
    warn 'HTTPS pending: hq-srv ca; isp https; hq-cli trust'
    FAIL=$((FAIL+1))
  fi
  summary
}
hq_srv_check() {
  local h ports
  for h in "$WEB" "$DOCKER"; do
    chk "CA signed certificate for $h" openssl verify -CAfile "$CA/ca.crt" -verify_hostname "$h" "$CA/$h.crt"
    if [[ -f $CA/$h.crt ]]; then openssl x509 -in "$CA/$h.crt" -noout -dates; fi
  done
  chk 'atop active' systemctl is-active --quiet atop.service
  chk 'atop interval 420 s' bash -c 'grep -Eq "ExecStart=.* 420'\''?$" /etc/systemd/system/atop.service.d/demo3.conf /etc/systemd/system/atop.service 2>/dev/null && grep -Eq "^(LOG)?INTERVAL=420$" /etc/sysconfig/atop /etc/default/atop 2>/dev/null'
  chk 'CUPS active' systemctl is-active --quiet cups
  chk 'PDF printer available' lpstat -p "$QUEUE"
  chk 'fail2ban active' systemctl is-active --quiet fail2ban
  chk 'sshd jail active' fail2ban-client status sshd
  chk 'sshd maxretry = 3' bash -c '[[ $(fail2ban-client get sshd maxretry) == 3 ]]'
  chk 'sshd bantime = 60' bash -c '[[ $(fail2ban-client get sshd bantime) == 60 ]]'
  warn 'Manual: print a PDF, test a ban from a separate lab client.'
  summary
}
hq_cli_check() {
  chk 'DNS: WEB' getent ahostsv4 "$WEB"
  chk 'DNS: Docker' getent ahostsv4 "$DOCKER"
  chk 'CA installed' test -s /etc/pki/ca-trust/source/anchors/au-team-demo3.crt
  chk 'WEB requires auth, TLS verified using system trust' http_code 401 "https://$WEB/"
  chk 'WEB auth works' http_good -u "WEB:$PASS" "https://$WEB/"
  chk 'Docker works, TLS verified using system trust' http_good "https://$DOCKER/"
  chk 'PDF is default printer' bash -c 'LC_ALL=C lpstat -d | grep -Fx "system default destination: $1"' _ "$QUEUE"
  warn 'Manual: login with an imported user, test websites in actual browser, print test page; verify backup node.'
  if [[ -n ${TEST_USER:-} ]]; then chk "Imported account visible: $TEST_USER" id "$TEST_USER"; fi
  summary
}
br_srv_check() {
  local h
  chk 'Samba domain available' samba-tool domain info 127.0.0.1
  chk 'Import attempted successfully (marker only)' test -s "$STATE/import.sha"
  for h in hq-srv hq-cli; do
    chk "Ansible report for $h" bash -c 'find /etc/ansible/PC-INFO -maxdepth 1 -type f \( -iname "$1.yml" -o -iname "$1.$2.yml" \) -size +0c | grep -q .' _ "$h" "$DOMAIN"
  done
  warn 'Manual: compare CSV attributes/passwords with imported accounts and inspect report IP/hostname.'
  summary
}
# Each step runs in its own shell with errexit. A failed substep stops full setup.
run_step() {
  local step=$1 fn="${ROLE//-/_}_$1"
  declare -F "$fn" >/dev/null || die "Unknown step: $ROLE $step"
  log "=== $ROLE $step ==="
  "$fn"
}
inventory_target() {
  local role=$1 ip=$2
  (cd /etc/ansible && ansible-inventory -i hosts --list) | python3 -c '
import json, sys
hosts = json.load(sys.stdin)["_meta"]["hostvars"]
role, ip = sys.argv[1:]
matches = [h for h, v in hosts.items() if h.lower().split(".")[0] == role or
           str(v.get("ansible_host", h)).lower().split(".")[0] == role or
           str(v.get("ansible_host", h)) == ip]
if len(matches) != 1:
    sys.exit(f"{role}: expected one inventory entry, found {matches}")
print(matches[0])' "$role" "$ip"
}

# Reuse the working task-2 Ansible transport (user, port, key and become settings).
configure_gost() (
  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' EXIT
if ! rpm -q openssl-gost-engine >/dev/null; then pkg openssl-gost-engine; fi
control openssl-gost enabled
# Use the same algorithm registration and request defaults on all three hosts.
export OPENSSL_CONF="$tmp/gost.cnf"
cat > "$OPENSSL_CONF" <<'CONF'
openssl_conf = init
[init]
engines = engines
[engines]
gost = gost_engine
[gost_engine]
engine_id = gost
default_algorithms = ALL
[req]
distinguished_name = dn
[dn]
CONF
openssl engine -t gost
CA=/root/demo3-ca-gost
gost_cert() {
  local file=$1
  openssl x509 -in "$file" -noout -text | grep -Ei 'Signature Algorithm:.*(gost|стрибог|3410-2012)' >/dev/null
}
verify_leaf() {
  gost_cert "$1/$2.crt" &&
    openssl verify -engine gost -purpose sslserver -verify_hostname "$2" -trusted "$1/ca.crt" "$1/$2.crt" &&
    openssl x509 -in "$1/$2.crt" -checkend 86400 -noout
}
issue() {
  local host stage
  exec 9>/run/demo3-gost-ca.lock
  flock 9
  install -d -m 700 "$CA"
  stage=$(mktemp -d "$CA/.incoming.XXXXXX")
  trap "rm -rf -- $(printf '%q' "$stage"); rm -rf -- $(printf '%q' "$tmp")" EXIT
  if [[ ! -s $CA/ca.key || ! -s $CA/ca.crt ]] ||
    ! gost_cert "$CA/ca.crt" ||
    ! openssl x509 -in "$CA/ca.crt" -checkend 86400 -noout ||
    [[ $(openssl x509 -in "$CA/ca.crt" -noout -subject -nameopt RFC2253) != "subject=CN=hq-srv.$DOMAIN,O=$DOMAIN,C=RU" ]] ||
    ! openssl verify -engine gost -check_ss_sig -trusted "$CA/ca.crt" "$CA/ca.crt" ||
    ! cmp -s <(openssl pkey -in "$CA/ca.key" -pubout) <(openssl x509 -in "$CA/ca.crt" -pubkey -noout); then
    openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:TCB -out "$stage/ca.key"
    openssl req -new -x509 -key "$stage/ca.key" -md_gost12_256 -days 30 -subj "/C=RU/O=$DOMAIN/CN=hq-srv.$DOMAIN" -addext subjectKeyIdentifier=hash -addext authorityKeyIdentifier=keyid:always -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' -out "$stage/ca.crt"
    gost_cert "$stage/ca.crt"
    openssl verify -engine gost -check_ss_sig -trusted "$stage/ca.crt" "$stage/ca.crt"
    mv "$stage/ca.key" "$stage/ca.crt" "$CA/"
  fi
  ln -s "$CA/ca.crt" "$stage/ca.crt"
  for host in "$WEB" "$DOCKER"; do
    if [[ -s $CA/$host.key && -s $CA/$host.crt ]] &&
      verify_leaf "$CA" "$host" &&
      cmp -s <(openssl pkey -in "$CA/$host.key" -pubout) <(openssl x509 -in "$CA/$host.crt" -pubkey -noout); then continue; fi
    openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out "$stage/$host.key"
    openssl req -new -md_gost12_256 -key "$stage/$host.key" -subj "/C=RU/O=$DOMAIN/CN=$host" -out "$stage/site.csr"
    printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyAgreement\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:%s\n' "$host" > "$stage/extensions"
    openssl x509 -req -in "$stage/site.csr" -CA "$CA/ca.crt" -CAkey "$CA/ca.key" -CAcreateserial -md_gost12_256 -days 30 -extfile "$stage/extensions" -out "$stage/$host.crt"
    verify_leaf "$stage" "$host"
    mv "$stage/$host.key" "$stage/$host.crt" "$CA/"
  done
  for host in ca "$WEB" "$DOCKER"; do
    echo "$host"
    openssl x509 -in "$CA/$host.crt" -noout -enddate
    openssl x509 -in "$CA/$host.crt" -noout -text | awk '/Signature Algorithm:/ && !printed++ {print}'
  done
}
case "$ROLE" in
  hq-srv) issue ;;
  hq-cli)
    fetch_ca_file "${CA_SSH_HOST:-$HQ_SRV}" ca.crt "$tmp/ca.crt"
    gost_cert "$tmp/ca.crt"
    openssl verify -engine gost -check_ss_sig -trusted "$tmp/ca.crt" "$tmp/ca.crt"
    install -d /etc/pki/ca-trust/source/anchors
    install -m 644 "$tmp/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-demo3-gost.crt
    update-ca-trust extract
    local certmgr=/opt/cprocsp/bin/amd64/certmgr installer
    if [[ ! -x $certmgr ]]; then
      pkg cryptopro-preinstall
      mkdir "$tmp/csp"
      tar -xf /root/demo3-csp.tgz -C "$tmp/csp"
      installer=$(firstfile "$tmp/csp" install.sh)
      [[ -n $installer ]] || die 'В архиве КриптоПро не найден install.sh'
      (cd "$(dirname "$installer")"; bash ./install.sh </dev/null)
    fi
    "$certmgr" -inst -store mRoot -file "$tmp/ca.crt"
    hq_cli_gost_user
    echo 'ГОСТ CA добавлен в систему и uRoot пользователя. Перезапусти браузер с поддержкой ГОСТ.'
    ;;
  isp)
    # Keep the working RSA files available and restore the active config on failure.
    site=/etc/nginx/sites-available.d/demo3.conf
    [[ -s $site && -s /etc/nginx/demo3.htpasswd ]] || die 'Сначала настрой сайты задания 3 на ISP.'
    grep -Eq '^[[:space:]]*ssl_certificate[[:space:]]' "$site" || die 'Сначала настрой HTTPS задания 3 на ISP.'
    exec 9>/run/demo3-gost-isp.lock
    flock 9
    cp "$site" "$tmp/site.conf"
    TLS=$(mktemp -d /etc/nginx/demo3-gost.XXXXXX)
    changed=0
    rollback() {
      local rc=$?
      if (( rc != 0 )); then
        if (( changed )); then
          install -m 644 "$tmp/site.conf" "$site"
          systemctl restart nginx || warn 'Проверь journalctl -u nginx'
        fi
        rm -rf -- "$TLS"
        warn 'Проверка ГОСТ TLS не прошла. Восстановили предыдущий конфиг.'
      fi
      rm -rf -- "$tmp"
    }
    trap rollback EXIT
    source_host=${CA_SSH_HOST:-$HQ_RTR_WAN}
    fetch_ca_file "$source_host" ca.crt "$TLS/ca.crt"
    gost_cert "$TLS/ca.crt"
    for host in "$WEB" "$DOCKER"; do
      fetch_ca_file "$source_host" "$host.crt" "$TLS/$host.crt"
      fetch_ca_file "$source_host" "$host.key" "$TLS/$host.key"
      verify_leaf "$TLS" "$host"
    done
    # Replace certificate paths but retain each host's upstream and authentication.
    sed -E "
      /^[[:space:]]*ssl_ciphers[[:space:]]/d
      s@^([[:space:]]*ssl_certificate(_key)?[[:space:]]+).*/([^/;]+);@\1$TLS/\3;@
      s@^([[:space:]]*)ssl_protocols[[:space:]].*;@\1ssl_protocols TLSv1.2;\n\1ssl_ciphers GOST2012-GOST8912-GOST8912;@
    " "$tmp/site.conf" > "$tmp/gost-site.conf"
    grep -Fq "$TLS/$WEB.crt" "$tmp/gost-site.conf"
    grep -Fq "$TLS/$DOCKER.crt" "$tmp/gost-site.conf"
    changed=1
    install -m 644 "$tmp/gost-site.conf" "$site"
    nginx -t
    systemctl restart nginx
    local address attempt
    for host in "$WEB" "$DOCKER"; do
      if [[ $host == "$WEB" ]]; then address=$ISP_BR; else address=$ISP_HQ; fi
      for ((attempt=1; attempt<=15; attempt++)); do
        if timeout 1 bash -c 'exec 3<>"/dev/tcp/$1/443"' _ "$address" 2>/dev/null; then break; fi
        sleep 1
      done
      if (( attempt > 15 )); then
        ss -ltn >&2 || :
        journalctl -u nginx -n 20 --no-pager >&2 || :
        die "nginx не принимает HTTPS на $address:443 ($host)"
      fi
      timeout 10 openssl s_client -connect "$address:443" -servername "$host" -tls1_2 -cipher GOST2012-GOST8912-GOST8912 -verify_hostname "$host" -verify_return_error -CAfile "$TLS/ca.crt" -brief </dev/null
    done
    echo 'Оба сайта прошли проверку ГОСТ TLS на ISP.'
    ;;
esac
)
hq_srv_gost() { configure_gost; }
# Import the trusted lab CA as the actual browser user, not as root.
hq_cli_certmgr_user() {
  if (( EUID == 0 )); then
    (cd "$browser_home" && runuser -u "$browser_user" -- env -i HOME="$browser_home" USER="$browser_user" LOGNAME="$browser_user" PATH=/usr/bin:/bin LANG=C bash -c 'umask 022; exec "$@"' _ "$certmgr" "$@")
  else
    (umask 022; "$certmgr" "$@")
  fi
}
hq_cli_gost_user() {
  local browser_user browser_home certmgr ca uid fingerprint listing output
  certmgr=/opt/cprocsp/bin/amd64/certmgr
  ca=/etc/pki/ca-trust/source/anchors/au-team-demo3-gost.crt
  if (( EUID == 0 )); then
    browser_user=${GOST_BROWSER_USER:-user}
  else
    browser_user=$(id -un)
  fi
  uid=$(id -u "$browser_user") || die "Пользователь $browser_user не найден; задай GOST_BROWSER_USER."
  [[ $uid != 0 ]] || die 'Нужен обычный пользователь браузера, не root.'
  browser_home=$(getent passwd "$browser_user" | cut -d: -f6)
  [[ -d $browser_home && -x $certmgr && -r $ca && -s $ca ]] || die 'Нужны домашний каталог пользователя, certmgr и ГОСТ CA (hq-cli gost).'
  fingerprint=$(openssl x509 -in "$ca" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')
  [[ $fingerprint =~ ^[[:xdigit:]]{40}$ ]] || die 'Не удалось получить отпечаток ГОСТ CA'
  openssl x509 -in "$ca" -noout -checkend 0 || die 'Срок действия ГОСТ CA истёк'
  log "Импорт ГОСТ CA: пользователь=$browser_user UID=$uid HOME=$browser_home SHA1=$fingerprint"
  # The CA was already verified by the deployment step. Do not wait for a TTY prompt.
  if ! output=$(hq_cli_certmgr_user -inst -store uRoot -file "$ca" -silent 2>&1); then
    printf '%s\n' "$output"
    die 'certmgr завершился ошибкой при импорте в uRoot'
  fi
  printf '%s\n' "$output"
  # Verify by reading the real user store AFTER import, not by trusting the install message.
  if ! listing=$(hq_cli_certmgr_user -list -store uRoot -thumbprint "$fingerprint" 2>&1); then
    printf '%s\n' "$listing"
    die 'Не удалось прочитать uRoot пользователя'
  fi
  printf '%s\n' "$listing"
  printf '%s\n' "$listing" | grep -Eiq 'ErrorCode:[[:space:]]*0x00000000' || die 'certmgr не подтвердил успешное чтение uRoot'
  if ! printf '%s\n' "$listing" | grep -Ei 'SHA1 (Hash|Thumbprint)' | tr -d '[:space:]:' | grep -Fi "$fingerprint" >/dev/null; then
    die 'Отпечаток нужного ГОСТ CA не найден в uRoot после импорта'
  fi
  log "Проверено: нужный ГОСТ CA находится в uRoot пользователя $browser_user"
  warn 'Это проверка хранилища, не браузера. Полностью закрой и заново открой браузер с поддержкой ГОСТ.'
}
hq_cli_gost() { configure_gost; }

br_srv_bacula() (
  cd /etc/ansible
base=/var/lib/demo3/bacula
mkdir -p "$base"
exec 9>"$base/lock"
flock -n 9 || die "На BR-SRV уже выполняется настройка Bacula"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
targets=$(ansible-inventory -i hosts --list | python3 -c '
import sys,json
v=json.load(sys.stdin)["_meta"]["hostvars"]
for role in ("hq-srv","hq-cli"):
 a=[(k,str(w.get("ansible_host",k))) for k,w in v.items() if role in (k.lower().split(".")[0],str(w.get("ansible_host","")).lower().split(".")[0])]
 if len(a)!=1: sys.exit("Проверь инвентарь для "+role)
 print(*a[0])')
read -r srv srvaddr <<< "$(head -1 <<< "$targets")"
read -r cli cliaddr <<< "$(tail -1 <<< "$targets")"
remote(){ ansible "$1" -i hosts -b -m shell -a "$2"; }
put(){ ansible "$1" -i hosts -b -m copy -a "src=$t/$2 dest=/etc/bacula/demo3/$2 mode=0600"; }
for key in sd fd console db; do
  [[ -s $base/$key ]] || openssl rand -hex 24 > "$base/$key"
done
sd=$(cat "$base/sd"); fd=$(cat "$base/fd"); con=$(cat "$base/console"); db=$(cat "$base/db")
IFS= read -rsp 'Пароль irpoadmin из задания: ' admin || die 'BR-SRV не получил пароль irpoadmin'
echo
[[ -n $admin && $admin != *\"* && $admin != *\\*  ]] || die 'Пароль irpoadmin пуст или содержит двойную кавычку либо обратную косую черту'
remote "$srv" 'apt-get update && apt-get install -y bacula13-director-mysql bacula13-client bacula13-console && install -d -g bacula -m 750 /etc/bacula/demo3'
remote "$cli" 'apt-get update && { for v in 13 11 9; do if apt-cache show "bacula$v-storage" 2>/dev/null | grep "^Package: bacula$v-storage$" >/dev/null; then break; fi; done; apt-get install -y "bacula$v-storage" "bacula$v-client"; } && install -d -g bacula -m 750 /etc/bacula/demo3 && install -d -o bacula -g bacula -m 750 /backup'
cat > "$t/catalog.sql" <<SQL
CREATE DATABASE IF NOT EXISTS demo3_bacula;
CREATE USER IF NOT EXISTS 'demo3_bacula'@'localhost' IDENTIFIED BY '$db';
GRANT ALL ON demo3_bacula.* TO 'demo3_bacula'@'localhost';
SQL
put "$srv" catalog.sql
cat > "$t/init-catalog.sh" <<'INIT'
set -eu
mysql < /etc/bacula/demo3/catalog.sql
ready() {
  mysql demo3_bacula -Nse 'SELECT VersionId FROM Version' | grep -Eq '^[0-9]+$' &&
    mysql demo3_bacula -e 'SELECT JobId FROM Job LIMIT 0; SELECT FileId FROM File LIMIT 0'
}
if ready 2>/dev/null; then exit 0; fi
files=$(rpm -qal | grep -Ei '/(make_mysql_tables(\.sh)?|mysql\.sql|make_bacula_tables)$' || true)
helper=$(printf '%s\n' "$files" | grep -Ei '/make_mysql_tables(\.sh)?$' | head -1)
schema=$(printf '%s\n' "$files" | grep -Ei '/bacula[^ ]*/.*mysql\.sql$' | head -1)
wrapper=$(printf '%s\n' "$files" | grep '/make_bacula_tables$' | head -1)
if [[ -f $helper ]]; then
  db_name=demo3_bacula sh "$helper"
elif [[ -f $schema ]]; then
  mysql demo3_bacula < "$schema"
elif [[ -f $wrapper ]]; then
  db_name=demo3_bacula sh "$wrapper" mysql
else
  echo 'В установленных RPM отсутствуют средства создания каталога Bacula MySQL.' >&2
  rpm -qa | grep -i bacula >&2
  exit 1
fi
ready
INIT
put "$srv" init-catalog.sh
remote "$srv" 'bash /etc/bacula/demo3/init-catalog.sh'
cat > "$t/sd.conf" <<CFG
Storage {
 Name = irpo-sd
 Working Directory = /var/lib/bacula
 Pid Directory = /run/bacula
}
Director {
 Name = irpo-dir
 Password = "$sd"
}
Device {
 Name = irpo-disk
 Media Type = File
 Archive Device = /backup
 Random Access = yes
 Removable Media = no
 Automatic Mount = yes
 Label Media = yes
}
Messages {
 Name = Standard
 director = irpo-dir = all
}
CFG
cat > "$t/fd.conf" <<CFG
Director {
 Name = irpo-dir
 Password = "$fd"
}
FileDaemon {
 Name = irpo-fd
 Working Directory = /var/lib/bacula
 Pid Directory = /run/bacula
}
Messages {
 Name = Standard
 director = irpo-dir = all
}
CFG
cat > "$t/dir.conf" <<CFG
Director {
 Name = irpo-dir
 Password = "$con"
 QueryFile = /etc/bacula/demo3/query.sql
 Working Directory = /var/lib/bacula
 Pid Directory = /run/bacula
 Messages = Standard
}
Catalog {
 Name = irpo-catalog
 dbname = demo3_bacula
 dbuser = demo3_bacula
 dbpassword = "$db"
}
Client {
 Name = irpo-fd
 Address = 127.0.0.1
 FDPort = 9102
 Catalog = irpo-catalog
 Password = "$fd"
}
Storage {
 Name = irpo-storage
 Address = "$cliaddr"
 SDPort = 9103
 Password = "$sd"
 Device = irpo-disk
 Media Type = File
}
FileSet {
 Name = irpo-etc
 Include {
  Options {
   signature = SHA256
  }
  File = /etc
 }
}
Pool {
 Name = irpo
 Pool Type = Backup
 Label Format = "irpo-"
 Maximum Volume Jobs = 1
 Recycle = no
 AutoPrune = no
}
Messages {
 Name = Standard
 console = all
 catalog = all
}
Schedule {
 Name = irpo-daily
 Run = Full daily at 23:00
}
Job {
 Name = HQ-SRV-etc
 Type = Backup
 Level = Full
 Client = irpo-fd
 FileSet = irpo-etc
 Storage = irpo-storage
 Pool = irpo
 Messages = Standard
 Schedule = irpo-daily
}
Job {
 Name = Restore-etc
 Type = Restore
 Client = irpo-fd
 FileSet = irpo-etc
 Storage = irpo-storage
 Pool = irpo
 Messages = Standard
 Where = /var/tmp/irpo-restore
}
Console {
 Name = irpoadmin
 Password = "$admin"
 JobACL = HQ-SRV-etc, Restore-etc
 PoolACL = irpo
 ClientACL = irpo-fd
 StorageACL = irpo-storage
 FileSetACL = irpo-etc
 CatalogACL = irpo-catalog
 CommandACL = run, restore, wait, status, list, messages, .jobs, .clients, .filesets, .pools, .storage
}
CFG
cat > "$t/console.conf" <<CFG
Director {
 Name = irpo-dir
 Address = localhost
 DIRport = 9101
 Password = "$con"
}
CFG
cp "$t/console.conf" "$t/irpoadmin.conf"
cat >> "$t/irpoadmin.conf" <<CFG
Console {
 Name = irpoadmin
 Password = "$admin"
}
CFG
for f in fd.conf dir.conf console.conf irpoadmin.conf; do put "$srv" "$f"; done
put "$cli" sd.conf
start(){ local target=$1 daemon=$2 cfg=$3
 remote "$target" "set -e; install -d -o bacula -g bacula /var/lib/bacula /run/bacula; bacula-$daemon -t -c /etc/bacula/demo3/$cfg; mkdir -p /etc/systemd/system/bacula-$daemon.service.d; printf '[Service]\\nType=simple\\nExecStartPre=\\nExecStartPre=/usr/sbin/bacula-$daemon -t -c /etc/bacula/demo3/$cfg\\nExecStart=\\nExecStart=/usr/sbin/bacula-$daemon -f -c /etc/bacula/demo3/$cfg\\n' > /etc/systemd/system/bacula-$daemon.service.d/demo3.conf; systemctl daemon-reload; systemctl enable bacula-$daemon; if ! systemctl restart bacula-$daemon || ! systemctl is-active --quiet bacula-$daemon; then journalctl -u bacula-$daemon -n 35 --no-pager >&2; exit 1; fi"
}
remote "$srv" 'touch /etc/bacula/demo3/query.sql; chgrp bacula /etc/bacula/demo3/dir.conf /etc/bacula/demo3/fd.conf /etc/bacula/demo3/console.conf /etc/bacula/demo3/irpoadmin.conf; chmod 640 /etc/bacula/demo3/dir.conf /etc/bacula/demo3/fd.conf /etc/bacula/demo3/console.conf /etc/bacula/demo3/irpoadmin.conf; install -o root -g bacula -m 640 /etc/bacula/demo3/dir.conf /etc/bacula/bacula-dir.conf; install -o root -g bacula -m 640 /etc/bacula/demo3/fd.conf /etc/bacula/bacula-fd.conf; install -o root -g bacula -m 640 /etc/bacula/demo3/console.conf /etc/bacula/bconsole.conf'
remote "$cli" 'chgrp bacula /etc/bacula/demo3/sd.conf && chmod 640 /etc/bacula/demo3/sd.conf && install -o root -g bacula -m 640 /etc/bacula/demo3/sd.conf /etc/bacula/bacula-sd.conf'
start "$cli" sd sd.conf
start "$srv" fd fd.conf
start "$srv" dir dir.conf
cat > "$t/verify.sh" <<'VERIFY'
set -eu
bc(){ bconsole -c /etc/bacula/demo3/console.conf; }
job(){
  result=$(printf '%s\n' "$1" | bc)
  id=$(sed -n 's/.*JobId=\([0-9][0-9]*\).*/\1/p' <<< "$result" | tail -1)
  [[ -n $id ]] || { echo "$result" >&2; return 1; }
  printf 'wait jobid=%s\n' "$id" | bc >&2
  [[ $(mysql -N demo3_bacula -e "SELECT JobStatus FROM Job WHERE JobId=$id") == T ]] || return 1
  echo "$id"
}
id=$(job 'run job=HQ-SRV-etc yes')
to=$(mktemp -d /var/tmp/irpo-restore.XXXXXX)
job "restore jobid=$id file=/etc/hosts restorejob=Restore-etc where=$to yes"
cmp /etc/hosts "$to/etc/hosts"
echo "Копия JobId=$id проверена восстановлением в $to"
VERIFY
put "$srv" verify.sh
remote "$srv" 'bash /etc/bacula/demo3/verify.sh'

# Keep a root-owned immutable copy of each completed single-job volume.
remote "$cli" 'set -eu; install -d -m 700 /backup/.protected; for vol in /backup/irpo-*; do test -f "$vol" || exit 1; dst=/backup/.protected/${vol##*/}; if ! test -f "$dst"; then tmp=$(mktemp /backup/.protected/.incoming.XXXXXX); cp --reflink=auto "$vol" "$tmp" && chmod 400 "$tmp" && mv "$tmp" "$dst" || exit 1; fi; chattr +i "$dst"; lsattr "$dst"; done'
)

br_srv_fleet() (
  cd /etc/ansible
  local srv cli script
  script=/root/demo3-fleet.sh
  srv=$(inventory_target hq-srv "$HQ_SRV")
  cli=$(inventory_target hq-cli "$HQ_CLI")
  ansible "$srv,$cli" -i hosts -b -m raw -a "/usr/bin/python3 -c 'import json' || (apt-get update && apt-get install -y python3 && /usr/bin/python3 -c 'import json')"
  ansible "$srv,$cli" -i hosts -b -m command -a 'id -u'
  mount_iso
  br_srv_import
  ansible "$srv" -i hosts -b -m script -a "$script hq-srv 3"
  br_srv_ansible
  ansible "$srv" -i hosts -b -m script -a "$script hq-srv check"
  ansible "$cli" -i hosts -b -m script -a "$script hq-cli 3"
)
br_srv_gost() (
  cd /etc/ansible
  local role target
  for role in hq-srv hq-cli; do
    if [[ $role == hq-srv ]]; then target=$(inventory_target "$role" "$HQ_SRV"); else target=$(inventory_target "$role" "$HQ_CLI"); fi
    if [[ $role == hq-cli ]]; then
      if ! ansible "$target" -i hosts -b -m shell -a 'test -x /opt/cprocsp/bin/amd64/certmgr || test -s /root/demo3-csp.tgz'; then
        local archive
        mount_iso
        archive=$(find "$ISO" -type f \( -iname '*linux*amd64*.tgz' -o -iname '*linux*adm64*.tgz' -o -iname '*linux*amd64*.tar.gz' \) -print -quit)
        [[ -n $archive ]] || die "Нужен КриптоПро для Linux x64 RPM: сохрани архив на HQ-CLI как /root/demo3-csp.tgz и повтори запуск с ISP"
        ansible "$target" -i hosts -b -m copy -a "src='$archive' dest=/root/demo3-csp.tgz mode=0600"
      fi
    fi
    ansible "$target" -i hosts -b -m script -a "/root/demo3-fleet.sh $role gost"
  done
)
br_srv_clientcheck() (
  cd /etc/ansible
  local cli
  cli=$(inventory_target hq-cli "$HQ_CLI")
  ansible "$cli" -i hosts -b -m script -a '/root/demo3-fleet.sh hq-cli check'
  br_srv_check
)

isp_all() {
  exec 9>/run/demo3-fleet.lock
  flock -n 9 || die "Another fleet run is active on ISP"
  local script=${BASH_SOURCE[0]} target="$SSH_USER@$BR_RTR_WAN"
  [[ -f $script ]] || die 'Use the README command which saves the script before launch.'
  need sshpass sshpass
  local -a transport=(sshpass -e ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -p "$SSH_PORT" "$target")
  export SSHPASS="${SSH_PASSWORD:-$PASS}"
  log 'Checking BR-SRV via port forwarding and installing the same script revision'
  local install_command
  install_command=$(cat <<'REMOTE'
set -eu
test "$(hostname -s | tr A-Z a-z)" = br-srv
umask 077
t=$(mktemp /root/demo3-fleet.XXXXXX)
trap 'rm -f "$t"' EXIT
cat > "$t"
bash -n "$t"
mv "$t" /root/demo3-fleet.sh
REMOTE
)
  # Quote the remote command for the login shell, including embedded single quotes.
  local quoted
  quoted=$(printf '%s' "$install_command" | sed "s/'/'\\\\''/g")
  "${transport[@]}" "sudo -n bash -c '$quoted'" < "$script"
  "${transport[@]}" 'sudo -n bash /root/demo3-fleet.sh br-srv fleet'
  isp_https
  isp_check
  "${transport[@]}" 'sudo -n bash /root/demo3-fleet.sh br-srv clientcheck'
  "${transport[@]}" 'sudo -n bash /root/demo3-fleet.sh br-srv gost'
  configure_gost
  local admin
  IFS= read -rsp 'Пароль irpoadmin из задания: ' admin
  printf '\n'
  [[ -n $admin ]] || die 'Введи пароль irpoadmin из задания'
  printf '%s\n' "$admin" | "${transport[@]}" 'sudo -n bash /root/demo3-fleet.sh br-srv bacula'
  log "Пункты 1–9 выполнены. HTTPS: ГОСТ."
}
usage() {
  cat <<'HELP'
Usage: bash demo3.sh ROLE STEP
  hq-srv 3 | ca | atop | cups | fail2ban | check
  br-srv 3 | import | ansible | check
  isp    all (coordinate tasks 1-9) | 3 | proxy | https | check
  hq-cli 3 | trust | gost | gost_user | cups | check
Recommended order: hq-srv 3; br-srv import; isp proxy; isp https;
                   hq-cli 3; br-srv ansible; then br-srv bacula.
For the complete setup run isp all.
See README.md for prerequisites, variables and verification.
HELP
}
main() {
  ROLE=${1:-}; STEP=${2:-}
  if [[ -z $ROLE || -z $STEP || $ROLE == -h || $ROLE == --help ]]; then usage; return 0; fi
  case "$ROLE" in isp|hq-srv|br-srv|hq-cli) ;; *) usage; die 'Unknown role';; esac
  # Allow the isolated certificate repair from the actual desktop user session.
  if [[ $ROLE == hq-cli && $STEP == gost_user && $EUID != 0 ]]; then
    [[ $(hostname -s | tr '[:upper:]' '[:lower:]') == hq-cli ]] || die 'Run on HQ-CLI'
    hq_cli_gost_user
    return
  fi
  [[ $EUID == 0 ]] || die 'Run as root: su -'
  local actual; actual=$(hostname -s | tr '[:upper:]' '[:lower:]')
  if [[ $actual != "$ROLE" && ${ALLOW_ROLE_MISMATCH:-0} != 1 ]]; then die "Hostname=$actual, requested role=$ROLE. Check machine or set ALLOW_ROLE_MISMATCH=1."; fi
  local logfile="/root/demo_${ROLE}_task3.log"
  # Preserve exit status of the real command, not just tee; no history deletion.
  touch "$logfile"; chmod 600 "$logfile"
  exec > >(tee -a "$logfile") 2>&1
  if [[ $ROLE == br-srv ]]; then export ANSIBLE_PYTHON_INTERPRETER=/usr/bin/python3; fi
  plan
  if [[ $STEP == 3 ]]; then
    case "$ROLE" in
      hq-srv) run_step ca; run_step atop; run_step cups; run_step fail2ban;;
      br-srv) run_step import; run_step ansible;;
      isp) run_step https;;
      hq-cli) run_step trust; run_step cups;;
    esac
  else run_step "$STEP"; fi
  log "Finished $ROLE $STEP. See $logfile."
  local report="/root/report_${ROLE}_task3_${STEP}.txt"
  { date -Is; hostname; ip -brief a; case "$ROLE" in
    isp) systemctl is-active nginx || :; nginx -t 2>&1 || :;;
    hq-srv) systemctl is-active atop cups fail2ban || :; lpstat -v || :; fail2ban-client status sshd || :;;
    br-srv) samba-tool user list || :; find /etc/ansible/PC-INFO -maxdepth 1 -type f -name '*.yml' 2>/dev/null || :;;
    hq-cli) lpstat -d || :;;
  esac; } > "$report" 2>&1
  chmod 600 "$report"; log "Report: $report"
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
