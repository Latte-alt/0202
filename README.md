# Практика на ALT Linux

## Задание 2

Автонастройка ALT Linux (ISP, HQ-SRV, BR-SRV, HQ-CLI) под root:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task2/demo2.sh) <роль> 2
```

Конфиги EcoRouter (`HQ-RTR`, `BR-RTR`) лежат в `task2/ecorouter/`. Проверка стенда после настройки: `br-srv checkall` (на BR-SRV) и `isp check` (на ISP).

[Порядок выполнения, адресация и проверка задания 2](task2/README.md)

### Восстановить HQ-CLI и Ansible на BR-SRV

**1. На HQ-CLI под root** восстанови присоединение к домену. Если Kerberos вывел `Password expired. You must change it now.`, сначала выполни в терминале:

```bash
kinit -c MEMORY:task2-password Administrator@AU-TEAM.IRPO
```

Введи старый пароль, затем новый дважды. После смены пароля повтори ввод в домен и введи уже **новый пароль Administrator**. При успехе скрипт покажет UID и группы `hquser1`.

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/c96b600cabc759f3d195e6ce0745b0a97d5b569b/task2/demo2.sh) hq-cli domain
```

**2. На BR-SRV под root** скопируй команду целиком. Она передаёт IP HQ-CLI явно, так как на этом стенде клиент имеет адрес `192.168.1.4`, а DNS возвращал `192.168.1.2`. Если адрес клиента изменится, посмотри его командой `ip -4 -br addr` на HQ-CLI и подставь новое значение. При успехе ожидается `pong` от четырёх устройств.

```bash
T2_HQ_CLI=192.168.1.4 bash <(curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/c96b600cabc759f3d195e6ce0745b0a97d5b569b/task2/demo2.sh) br-srv ansible
```

Если BR-SRV пишет, что с `192.168.1.4:22` нет TCP-соединения, выполни **на HQ-CLI под root** и сохрани вывод:

```bash
ip -4 -br addr
ss -lntp | grep sshd
ip route get 192.168.4.2
```

Ожидается адрес `192.168.1.4/28`, SSH на порту 22 и маршрут до BR-SRV. Если порт слушает, сравни маршрут HQ-CLI с маршрутом, который выведет скрипт на BR-SRV.

Для полной настройки BR-SRV тот же параметр ставится перед командой с `br-srv 2`.

## Задание 3 — запуск на ISP

Подключи Additional.iso к BR-SRV. Нужен готовый стенд задания 2. На ISP под root выполни:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh isp all
```

[Подготовка КриптоПро, проверка сайтов, Bacula и команды для сдачи](task3/README.md)

### Запасной запуск задания 3

Если новая версия дала сбой, на ISP под root запусти прежний скрипт:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3-previous.sh -o /root/demo3-previous.sh && bash /root/demo3-previous.sh isp all
```

Команда повторяет настройку прежней версией. Для восстановления состояния ВМ понадобится снимок Proxmox.

## Задание 4 — отдельный запуск на HQ-CLI

На HQ-CLI под root выполни:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task4/demo4.sh -o /root/demo4.sh && bash /root/demo4.sh
```

Понадобится доступ с HQ-CLI по SSH к HQ-SRV под sshuser с sudo без пароля. По умолчанию скрипт использует hq-srv.au-team.irpo и порт 2027. Для другого адреса или порта задай HQ_SRV и SSH_PORT. При запросе SSH введи пароль sshuser.

На HQ-SRV выполняются пункты 1–4: группа audit_team и пользователь auditor1, наследование группы и ACL в /opt/audit_data, проверка /var каждые пять минут и лимиты дескрипторов 1024/2048. Новый пароль для auditor1 при необходимости задай командой `passwd auditor1` на HQ-SRV.

Для пунктов 5–6 HQ-CLI отправляет журнал на HQ-SRV по HTTP на порт 19532. Сервер сохраняет его в /var/log/remote_journals/. В конце скрипт отправляет уникальное сообщение и проверяет его появление на сервере.

### Исправить только проверку диска

Если скрипт ранее выдал `printf: invalid format character`, на **HQ-SRV под root** выполни:

```bash
sed -i 's/ALERT: \/var is over 80%\\n/ALERT: \/var is over 80%%\\n/' /usr/local/bin/check_disk.sh && systemctl start check_disk.service
```

Потом повтори проверку на HQ-CLI по команде ниже.

### Проверка задания 4

На **HQ-CLI под root** скопируй команду. Она проверит обе машины по SSH с теми же параметрами `HQ_SRV` и `SSH_PORT`, что и установка. Если используется свой адрес или порт, передай их и при запуске проверки.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task4/check4.sh -o /root/check4.sh && bash /root/check4.sh
```

Проверка показывает `[OK]` или `[FAIL]` по каждому пункту. Она имитирует 80% и 81% заполнения во временном каталоге и отправляет одну контрольную запись через штатную службу журналов. Можно выполнить `bash /root/check4.sh` на HQ-SRV для локальных проверок сервера.

### Что знать для защиты задания 4

| Пункт | Что объяснить |
|---|---|
| 1. ACL | `audit_team` может читать, создавать и удалять файлы в `/opt/audit_data`. `other::---` закрывает доступ остальным обычным пользователям. Бит setgid в режиме `2770` передаёт группу новым файлам, а ACL по умолчанию задаёт наследуемые права. Проверка: `id auditor1` и `getfacl /opt/audit_data`. |
| 2. Диск | `df -P /var` показывает заполнение файловой системы с `/var`. Ровно при 80% запись не создаётся, при 81% и выше скрипт дописывает сообщение с датой в `/var/log/disk_alert.log`. |
| 3. Таймер | `check_disk.timer` запускает `check_disk.service` каждые пять минут. Сервис выполняет скрипт один раз за запуск. Расписание видно в `systemctl list-timers check_disk.timer`. |
| 4. Лимиты | В новой сессии `auditor1` мягкий предел открытых файловых дескрипторов равен 1024, жёсткий — 2048. Мягкий можно повысить до жёсткого. Команды `ulimit -Sn` и `ulimit -Hn` показывают значения. |
| 5. Отправка | `systemd-journal-upload` работает на HQ-CLI и отправляет записи на HQ-SRV по HTTP на порт 19532. |
| 6. Приём | `systemd-journal-remote` сохраняет записи на HQ-SRV в `/var/log/remote_journals/`. Контрольное сообщение создаёт `logger`, а на сервере его находит `journalctl -D /var/log/remote_journals -t demo4-check`. |

[Подготовка стенда задания 1](docs/00-start.md)
