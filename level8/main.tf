terraform {
  required_providers {
    yandex = {
      source = "yandex-cloud/yandex"
    }
  }
}

variable "cloud_id" {
  type = string
}

variable "folder_id" {
  type = string
}

variable "zone" {
  type    = string
  default = "ru-central1-a"
}

variable "ssh_public_key_path" {
  type    = string
  default = "~/.ssh/id_ed25519.pub"
}

provider "yandex" {
  cloud_id  = var.cloud_id
  folder_id = var.folder_id
  zone      = var.zone
}

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2404-lts"
}

resource "yandex_vpc_network" "net" {
  name = "hw4-lb-net"
}

resource "yandex_vpc_subnet" "subnet" {
  name           = "hw4-lb-subnet"
  zone           = var.zone
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.20.0.0/24"]
}

resource "yandex_vpc_security_group" "alb_sg" {
  name       = "hw4-alb-sg"
  network_id = yandex_vpc_network.net.id

  ingress {
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    protocol          = "TCP"
    port              = 30080
    predefined_target = "loadbalancer_healthchecks"
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_vpc_security_group" "test_vm_sg" {
  name       = "hw4-test-vm-sg"
  network_id = yandex_vpc_network.net.id

  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_vpc_security_group" "backend_sg" {
  name       = "hw4-backend-sg"
  network_id = yandex_vpc_network.net.id

  ingress {
    protocol          = "TCP"
    port              = 8080
    security_group_id = yandex_vpc_security_group.alb_sg.id
  }

  ingress {
    protocol          = "TCP"
    port              = 8080
    predefined_target = "loadbalancer_healthchecks"
  }

  ingress {
    protocol          = "TCP"
    port              = 22
    security_group_id = yandex_vpc_security_group.test_vm_sg.id
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

locals {
  ssh_pub   = trimspace(file(var.ssh_public_key_path))
  server_py = file("${path.module}/../code/simple_web/server.py")
  backends  = toset(["vm-1", "vm-2"])
}

resource "yandex_compute_instance" "backend" {
  for_each    = local.backends
  name        = each.key
  hostname    = each.key
  platform_id = "standard-v3"

  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 10
      type     = "network-hdd"
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.subnet.id
    nat                = false
    security_group_ids = [yandex_vpc_security_group.backend_sg.id]
  }

  metadata = {
    user-data = templatefile("${path.module}/cloud-init.yaml", {
      instance_name  = each.key
      ssh_public_key = local.ssh_pub
      server_py      = local.server_py
    })
  }
}

resource "yandex_compute_instance" "test_vm" {
  name        = "test-vm"
  hostname    = "test-vm"
  platform_id = "standard-v3"

  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 10
      type     = "network-ssd"
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.subnet.id
    nat                = true
    security_group_ids = [yandex_vpc_security_group.test_vm_sg.id]
  }

  metadata = {
    ssh-keys = "ubuntu:${local.ssh_pub}"
  }
}

resource "yandex_alb_target_group" "tg" {
  name = "hw4-tg"

  dynamic "target" {
    for_each = yandex_compute_instance.backend
    content {
      subnet_id  = yandex_vpc_subnet.subnet.id
      ip_address = target.value.network_interface[0].ip_address
    }
  }
}

resource "yandex_alb_backend_group" "bg" {
  name = "hw4-bg"

  http_backend {
    name             = "web-backend"
    weight           = 1
    port             = 8080
    target_group_ids = [yandex_alb_target_group.tg.id]

    load_balancing_config {
      panic_threshold = 0
    }

    healthcheck {
      timeout             = "1s"
      interval            = "2s"
      healthy_threshold   = 2
      unhealthy_threshold = 2

      http_healthcheck {
        path = "/health"
      }
    }
  }
}

resource "yandex_alb_http_router" "router" {
  name = "hw4-router"
}

resource "yandex_alb_virtual_host" "vh" {
  name           = "hw4-vh"
  http_router_id = yandex_alb_http_router.router.id
  authority      = ["*"]

  route {
    name = "root"
    http_route {
      http_match {
        path {
          prefix = "/"
        }
      }
      http_route_action {
        backend_group_id = yandex_alb_backend_group.bg.id
        timeout          = "10s"
      }
    }
  }
}

resource "yandex_alb_load_balancer" "alb" {
  name               = "hw4-alb"
  network_id         = yandex_vpc_network.net.id
  security_group_ids = [yandex_vpc_security_group.alb_sg.id]

  allocation_policy {
    location {
      zone_id   = var.zone
      subnet_id = yandex_vpc_subnet.subnet.id
    }
  }

  listener {
    name = "http"
    endpoint {
      address {
        external_ipv4_address {}
      }
      ports = [80]
    }
    http {
      handler {
        http_router_id = yandex_alb_http_router.router.id
      }
    }
  }
}

output "alb_ip" {
  value = yandex_alb_load_balancer.alb.listener[0].endpoint[0].address[0].external_ipv4_address[0].address
}

output "backend_ips" {
  value = { for k, vm in yandex_compute_instance.backend : k => vm.network_interface[0].ip_address }
}

output "test_vm_external_ip" {
  value = yandex_compute_instance.test_vm.network_interface[0].nat_ip_address
}

output "test_vm_internal_ip" {
  value = yandex_compute_instance.test_vm.network_interface[0].ip_address
}
