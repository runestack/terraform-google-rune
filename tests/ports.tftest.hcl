# Only real ports get a firewall rule.

mock_provider "google" {}

variables {
  ssh_public_key        = "ssh-ed25519 AAAA test"
  service_account_email = "rune@test-project.iam.gserviceaccount.com"
}

run "accepts_the_first_and_the_last_port" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [1, 65535]
  }
}

run "refuses_extra_port_0" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [8080, 0]
  }
  expect_failures = [var.extra_inbound_tcp_ports]
}

run "refuses_extra_port_65536" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [65536]
  }
  expect_failures = [var.extra_inbound_tcp_ports]
}

run "refuses_half_a_port" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [80.5]
  }
  expect_failures = [var.extra_inbound_tcp_ports]
}

run "refuses_grpc_port_0" {
  command = plan
  variables {
    grpc_port = 0
  }
  expect_failures = [var.grpc_port]
}

run "refuses_http_port_0" {
  command = plan
  variables {
    http_port = 0
  }
  expect_failures = [var.http_port]
}

run "refuses_grpc_port_65536" {
  command = plan
  variables {
    grpc_port = 65536
  }
  expect_failures = [var.grpc_port]
}

run "refuses_half_a_grpc_port" {
  command = plan
  variables {
    grpc_port = 80.5
  }
  expect_failures = [var.grpc_port]
}

run "refuses_http_port_65536" {
  command = plan
  variables {
    http_port = 65536
  }
  expect_failures = [var.http_port]
}

run "refuses_half_a_http_port" {
  command = plan
  variables {
    http_port = 80.5
  }
  expect_failures = [var.http_port]
}

run "names_the_http_port_on_the_loopback" {
  command = plan
  variables {
    http_port = 8080
  }
  assert {
    condition     = output.http_endpoint == "http://127.0.0.1:8080"
    error_message = "http_endpoint isn't where runed answers through a tunnel."
  }
}
