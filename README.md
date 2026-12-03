# Практика на ALT Linux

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
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/6758d1b58d778d4d31cda656583b639e1fc42ca9/task4/demo4.sh -o /root/demo4.sh && echo 'Задание 4: версия 6758d1b' && bash /root/demo4.sh
```

Понадобится доступ с HQ-CLI по SSH к HQ-SRV под sshuser с sudo без пароля. По умолчанию скрипт использует hq-srv.au-team.irpo и порт 2027. Для другого адреса или порта задай HQ_SRV и SSH_PORT. При запросе SSH введи пароль sshuser.

На HQ-SRV выполняются пункты 1–4: группа audit_team и пользователь auditor1, наследование группы и ACL в /opt/audit_data, проверка /var каждые пять минут и лимиты дескрипторов 1024/2048. Новый пароль для auditor1 при необходимости задай командой `passwd auditor1` на HQ-SRV.

Для пунктов 5–6 HQ-CLI отправляет журнал на HQ-SRV по HTTP на порт 19532. Сервер сохраняет его в /var/log/remote_journals/. В конце скрипт отправляет уникальное сообщение и проверяет его появление на сервере.

[Подготовка стенда задания 1](docs/00-start.md)
