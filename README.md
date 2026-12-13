# ИПР ДЗ 4: Облака

Дуванов Лука  
Баллы: 10 (уровень 8 + два бонуса за Terraform на 6 и 8)

## 4 балла

Вошел в консоль Yandex Cloud:

![консоль](screenshots/консоль.png)

## 6 баллов (+1 Terraform)

Поднял через [level6/main.tf](level6/main.tf): сеть `hw4-net`, подсеть `hw4-subnet`, группу безопасности `hw4-vm-sg` (открыт SSH 22) и ВМ `hw4-vm`

- Подсеть: `10.10.0.0/24`
- Внутренний IP: `10.10.0.27`
- Внешний IP: `46.21.246.163`

![сеть](screenshots/сеть.png)

![вм](screenshots/вм_6.png)

Зашел по ssh и проверил:

```sh
ssh ubuntu@46.21.246.163
hostname
ip -brief address
```

```text
hw4-vm
lo               UNKNOWN        127.0.0.1/8 ::1/128
eth0             UP             10.10.0.27/24 metric 100 fe80::d20d:e1ff:fe66:72bd/64
```

## 8 баллов (+1 Terraform)

Поднял через [level8/main.tf](level8/main.tf) и [level8/cloud-init.yaml](level8/cloud-init.yaml)

На `vm-1` и `vm-2` при старте запускается [code/simple_web/server.py](code/simple_web/server.py) на порту 8080 (`/health` для проверок)

Схема:

```text
клиент -> балансировщик hw4-alb (62.84.125.234:80)
              |-> vm-1 (10.20.0.19:8080, внешнего IP нет)
              |-> vm-2 (10.20.0.21:8080, внешнего IP нет)

test-vm (10.20.0.23) -x-> vm-1:8080, vm-2:8080 (доступ закрыт)
```

Доступ (подсеть `10.20.0.0/24`):
- `hw4-alb-sg`: порт 80 открыт для всех, 30080 для health checks балансировщика
- `hw4-backend-sg` (`vm-1`, `vm-2`): порт 8080 только от `hw4-alb-sg` и health checks; порт 22 от `hw4-test-vm-sg` (чтобы зайти и остановить сервис под проверку)
- `hw4-test-vm-sg` (`test-vm`): порт 22

У `vm-1` и `vm-2` публичных IP нет:

![список вм](screenshots/вм_8.png)

![правила доступа](screenshots/правила_sg.png)

### 1. Ответы от обеих ВМ

Обе ВМ прошли `/health` каждые 2с:

![health ok](screenshots/health_ok.png)

```sh
for i in 1 2 3 4 5 6; do curl http://62.84.125.234; echo; done
```

```text
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-1", "hostname": "vm-1"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-1", "hostname": "vm-1"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
```

### 2. Отключение одной ВМ

Зашел через `test-vm` на `vm-1` и остановил сервис:

```sh
ssh -A ubuntu@62.84.126.10
ssh ubuntu@10.20.0.19 "sudo systemctl stop simple-web"
```

Health check пометил `10.20.0.19` как `UNHEALTHY`:

![health fail](screenshots/health_fail.png)

После чего все запросы пошли на `vm-2`:

```sh
for i in 1 2 3 4 5 6; do curl http://62.84.125.234; echo; done
```

```text
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
{"message": "Hello from vm-2", "hostname": "vm-2"}
```

### 3. Прямой доступ закрыт

Есть попробовать стучаться на порт 8080 напрямую с `test-vm`, то получаю тамаут:

```sh
ssh ubuntu@62.84.126.10
curl --max-time 5 http://10.20.0.19:8080/
curl --max-time 5 http://10.20.0.21:8080/
```

```text
curl: (28) Connection timed out after 5002 milliseconds
curl: (28) Connection timed out after 5002 milliseconds
```

## Terraform

В папке `level6` или `level8` создать `terraform.tfvars`:

```hcl
cloud_id            = "b1g..."
folder_id           = "b1g..."
ssh_public_key_path = "~/.ssh/id_ed25519.pub"
```

Запуск и удаление:

```sh
cd level8
export YC_TOKEN=$(yc iam create-token)
terraform init
terraform plan
terraform apply
terraform destroy
```

Команду выполнил, облачные ресурсы освобождены