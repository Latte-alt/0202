# Задание 2 (ALT Linux + EcoRouter)

Linux-машины (ISP, HQ-SRV, BR-SRV, HQ-CLI) настраиваются одной командой от root (`su -`):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) <роль> 2
```

Команды для EcoRouter (HQ-RTR, BR-RTR) лежат в [ecorouter/](ecorouter/). Конфиг роутера можно вывести на экран: `bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) hq-rtr 2` (или `br-rtr 2`).

## Порядок выполнения

| # | Машина | Команда |
|---|---|---|
| 1 | ISP | `isp 2` (chrony, stratum 5) |
| 2 | HQ-RTR | [ecorouter/hq-rtr-2.txt](ecorouter/hq-rtr-2.txt) (проброс 8080 и 2027) |
| 3 | BR-RTR | [ecorouter/br-rtr-2.txt](ecorouter/br-rtr-2.txt) (проброс 8080 и 2027, NTP) |
| 4 | HQ-SRV | `hq-srv 2` (RAID0 md0 → /raid, NFS, chrony, apache+mariadb, DNS для домена) |
| 5 | BR-SRV | `br-srv samba` (пользователи hquser1–5, группа hq, политика паролей) — **до HQ-CLI** |
| 6 | HQ-CLI | `hq-cli 2` (домен, sudo для hq, NFS, chrony, Яндекс Браузер), затем `reboot` и `id hquser1` |
| 7 | BR-SRV | `br-srv 2` (chrony, docker testapp, ansible; Samba повторно не тронет) |

## Повторный запуск и адресация стенда

Любой шаг можно запускать сколько угодно раз: скрипт не создаёт пользователей повторно, не пересоздаёт RAID и не заливает `dump.sql` второй раз. Если что-то пошло не так, исправьте причину и запустите ту же команду ещё раз.

Задание 2 делается на отдельном стенде преподавателя, где сеть уже настроена. Адреса машин скрипт берёт сам: свой с интерфейса, остальные через DNS стенда (`hq-srv.au-team.irpo` и т.д.) и печатает их в начале. Если DNS не ответит, подставляются адреса стенда:

| Машина | Адрес на стенде Задания 2 |
|---|---|
| ISP | 172.16.1.1 (к HQ), 172.16.2.1 (к BR), WAN 192.168.100.x по DHCP |
| HQ-RTR | isp 172.16.1.2, hq.100 192.168.0.1/27, hq.200 192.168.1.1/28, hq.999 192.168.2.1/29, tunnel 172.16.0.1/30 |
| BR-RTR | isp 172.16.2.2, br 192.168.3.1/30, tunnel 172.16.0.2/30 |
| HQ-SRV | 192.168.0.2 |
| HQ-CLI | DHCP, сеть 192.168.1.0/28 |
| BR-FW | 192.168.3.2/30, 192.168.4.1/28 |
| BR-SRV | 192.168.4.2/28, Samba DC `au-team.irpo` / `AU-TEAM` |

BR-SRV находит HQ-CLI по метке его службы SSH. Если адрес из DNS или старого инвентаря не подходит, скрипт ищет метку в клиентской подсети /28. При настройке с нуля метку добавляет обычный запуск `hq-cli 2`. На уже настроенном стенде достаточно один раз обновить SSH на HQ-CLI под root:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) hq-cli ssh
```

Затем на BR-SRV под root обнови инвентарь:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) br-srv ansible
```

Если нужно задать адрес вручную: `T2_HQ_SRV=... T2_BR_SRV=... T2_HQ_CLI=... T2_HQ_CLI_NET=...`.

Шаги можно запускать по отдельности, например `hq-srv web`, `br-srv ansible`, `hq-cli domain`. Полный список выводит `bash demo2.sh` без аргументов.

Пароль администратора Samba DC, если он не `P@ssw0rd`, передаётся так:
`ADMIN_PASS='...' bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) hq-cli 2`.

## Быстрая проверка Задания 2

Две команды проверяют все 9 пунктов и ничего не меняют. По каждому пункту выводится `[OK]` или `[FAIL]`, в конце итог.

На BR-SRV проверяется сам BR-SRV, а также HQ-SRV и HQ-CLI: на них скрипт заходит по SSH как `sshuser`.

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) br-srv checkall
```

На ISP проверяются NTP-сервер (stratum 5, клиенты) и пробросы портов 8080/2027 на обоих роутерах:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) isp check
```

Можно проверить и одну машину: `hq-srv check`, `hq-cli check`, `br-srv check`.

## Отчёт

После каждого шага в `/root/report_<роль>_task<N>.txt` сохраняются выводы команд (`ip a`, маршруты, конфиги и т.п.). Их можно скопировать в отчёт. Полный лог лежит в `/root/demo_<роль>.log`.

## Что проверить руками

- Имена портов EcoRouter (`show port brief`): в конфигах указаны адреса `192.168.0.2` (HQ-SRV) и `192.168.4.2` (BR-SRV) — если у вас отличаются, замените перед вводом.
- `index.php` на HQ-SRV: скрипт подставляет `web / P@ssw0rd / webdb` и выводит строки подключения, их стоит проверить.
- `compose.yaml` из ISO: приложение должно публиковаться на порту `8080`.
