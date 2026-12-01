#!/bin/bash
# Replace the certificates on a configured task-3 lab.
set -Eeuo pipefail
umask 077
[[ $EUID == 0 ]] || { echo 'Запусти под root'; exit 1; }
ROLE=$(hostname -s | tr A-Z a-z)
case "$ROLE" in hq-srv|hq-cli|isp) ;; *) echo 'Нужна HQ-SRV, HQ-CLI или ISP'; exit 1;; esac
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/25778ba4bac69241a037d756eaea55e54fb892a1/task3/demo3.sh -o "$tmp/base.sh"
source "$tmp/base.sh"
plan
if ! rpm -q openssl-gost-engine >/dev/null; then pkg openssl-gost-engine; fi
control openssl-gost enabled
openssl engine -t gost
CA=/root/demo3-ca-gost
gost_cert() {
  local file=$1
  openssl x509 -in "$file" -noout -text | grep -Ei 'Signature Algorithm:.*(gost|стрибог|3410-2012)' >/dev/null
}
verify_leaf() {
  gost_cert "$1/$2.crt" &&
    openssl verify -purpose sslserver -verify_hostname "$2" -CAfile "$1/ca.crt" "$1/$2.crt" &&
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
    ! openssl verify -check_ss_sig -CAfile "$CA/ca.crt" "$CA/ca.crt" ||
    ! cmp -s <(openssl pkey -in "$CA/ca.key" -pubout) <(openssl x509 -in "$CA/ca.crt" -pubkey -noout); then
    openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:TCA -out "$stage/ca.key"
    openssl req -new -x509 -key "$stage/ca.key" -md_gost12_256 -days 3650 -subj '/CN=AU-TEAM GOST Root CA' -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' -out "$stage/ca.crt"
    gost_cert "$stage/ca.crt"
    openssl verify -check_ss_sig -CAfile "$stage/ca.crt" "$stage/ca.crt"
    mv "$stage/ca.key" "$stage/ca.crt" "$CA/"
  fi
  ln -s "$CA/ca.crt" "$stage/ca.crt"
  for host in "$WEB" "$DOCKER"; do
    if [[ -s $CA/$host.key && -s $CA/$host.crt ]] &&
      verify_leaf "$CA" "$host" &&
      cmp -s <(openssl pkey -in "$CA/$host.key" -pubout) <(openssl x509 -in "$CA/$host.crt" -pubkey -noout); then continue; fi
    openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:TCA -out "$stage/$host.key"
    openssl req -new -key "$stage/$host.key" -md_gost12_256 -subj "/CN=$host" -out "$stage/site.csr"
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
    openssl verify -check_ss_sig -CAfile "$tmp/ca.crt" "$tmp/ca.crt"
    install -d /etc/pki/ca-trust/source/anchors
    install -m 644 "$tmp/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-demo3-gost.crt
    update-ca-trust extract
    echo 'ГОСТ CA добавлен. Перезапусти браузер с поддержкой ГОСТ.'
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
    for host in "$WEB" "$DOCKER"; do
      timeout 10 openssl s_client -connect 127.0.0.1:443 -servername "$host" -tls1_2 -cipher GOST2012-GOST8912-GOST8912 -verify_hostname "$host" -verify_return_error -CAfile "$TLS/ca.crt" -brief </dev/null
    done
    echo 'Оба сайта прошли проверку ГОСТ TLS на ISP.'
    ;;
esac
