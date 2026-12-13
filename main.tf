terraform {
  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "~> 0.264.0"
    }
  }
}
variable "folder_id" { type = string }
variable "cloud_id" { type = string }
variable "public_key" { type = string }
variable "client" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.client)) && endswith(var.client, "/32")
    error_message = "Single IPv4 /32 required."
  }
}
variable "backend_count" {
  type    = number
  default = 2
  validation {
    condition     = contains([2, 3], var.backend_count)
    error_message = "Use 2 or 3 to conserve shared quotas."
  }
}
provider "yandex" {
  folder_id = var.folder_id
  cloud_id  = var.cloud_id
  zone      = "ru-central1-a"
}
data "yandex_compute_image" "os" {
  for_each  = toset(["ubuntu-2404-lts", "nat-instance-ubuntu"])
  family    = each.key
  folder_id = "standard-images"
}
resource "yandex_vpc_network" "net" { name = "hw2-network" }
resource "yandex_vpc_subnet" "edge" {
  name           = "hw2-edge"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.72.0.0/24"]
}
resource "yandex_vpc_route_table" "rt" {
  name       = "hw2-route"
  network_id = yandex_vpc_network.net.id
  static_route {
    destination_prefix = "0.0.0.0/0"
    next_hop_address   = yandex_compute_instance.edge["nat"].network_interface[0].ip_address
  }
}
resource "yandex_vpc_subnet" "private" {
  name           = "hw2-private"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.net.id
  route_table_id = yandex_vpc_route_table.rt.id
  v4_cidr_blocks = ["10.72.1.0/24"]
}
locals {
  private = merge({ db = "10.72.1.10" }, { for n in range(var.backend_count) : "app${n + 1}" => "10.72.1.${20 + n}" })
  rules = {
    nat   = [["TCP", 22, var.client], ["TCP", 80, "10.72.1.0/24"], ["TCP", 443, "10.72.1.0/24"]]
    nginx = [["TCP", 80, var.client], ["TCP", 22, "10.72.0.10/32"]]
    app   = [["TCP", 8080, "10.72.0.11/32"], ["TCP", 22, "10.72.0.10/32"]]
    db    = concat([["TCP", 22, "10.72.0.10/32"]], [for k, v in local.private : ["TCP", 8123, "${v}/32"] if k != "db"])
  }
}
resource "yandex_vpc_security_group" "sg" {
  for_each   = local.rules
  name       = "hw2-${each.key}"
  network_id = yandex_vpc_network.net.id
  dynamic "ingress" {
    for_each = each.value
    content {
      protocol       = ingress.value[0]
      port           = tonumber(ingress.value[1])
      v4_cidr_blocks = [ingress.value[2]]
    }
  }
  dynamic "egress" {
    for_each = concat([["TCP", 80, "0.0.0.0/0"], ["TCP", 443, "0.0.0.0/0"], ["UDP", 53, "10.72.0.0/23"], ["TCP", 53, "10.72.0.0/23"]], each.key == "nat" ? [["TCP", 22, "10.72.0.0/23"]] : [], each.key == "nginx" ? [["TCP", 8080, "10.72.1.0/24"]] : [], each.key == "app" ? [["TCP", 8123, "10.72.1.10/32"]] : [])
    content {
      protocol       = egress.value[0]
      port           = tonumber(egress.value[1])
      v4_cidr_blocks = [egress.value[2]]
    }
  }
}
resource "yandex_compute_instance" "edge" {
  for_each    = { nat = "10.72.0.10", nginx = "10.72.0.11" }
  name        = "hw2-${each.key}"
  zone        = "ru-central1-a"
  platform_id = "standard-v3"
  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }
  scheduling_policy { preemptible = true }
  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.os[each.key == "nat" ? "nat-instance-ubuntu" : "ubuntu-2404-lts"].id
      size     = 15
      type     = "network-hdd"
    }
  }
  network_interface {
    subnet_id          = yandex_vpc_subnet.edge.id
    ip_address         = each.value
    nat                = true
    security_group_ids = [yandex_vpc_security_group.sg[startswith(each.key, "app") ? "app" : each.key].id]
  }
  metadata = { "ssh-keys" = sensitive("ubuntu:${trimspace(file(pathexpand(var.public_key)))}") }
}
resource "yandex_compute_instance" "private" {
  for_each    = local.private
  name        = "hw2-${each.key}"
  zone        = "ru-central1-a"
  platform_id = "standard-v3"
  resources {
    cores         = 2
    core_fraction = 20
    memory        = 2
  }
  scheduling_policy { preemptible = true }
  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.os[each.key == "nat" ? "nat-instance-ubuntu" : "ubuntu-2404-lts"].id
      size     = 15
      type     = "network-hdd"
    }
  }
  network_interface {
    subnet_id          = yandex_vpc_subnet.private.id
    ip_address         = each.value
    nat                = false
    security_group_ids = [yandex_vpc_security_group.sg[startswith(each.key, "app") ? "app" : each.key].id]
  }
  metadata = { "ssh-keys" = sensitive("ubuntu:${trimspace(file(pathexpand(var.public_key)))}") }
}
output "nodes" {
  value = { for k, v in merge(yandex_compute_instance.edge, yandex_compute_instance.private) : k => { ip = v.network_interface[0].ip_address, public = v.network_interface[0].nat_ip_address } }
}
