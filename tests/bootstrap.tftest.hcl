# A bootstrapped instance that is stopped has no public address, and must still plan.

mock_provider "google" {}

variables {
  bootstrap_ssh_private_key = "unused"
  ssh_public_key            = "ssh-ed25519 AAAA test"
  service_account_email     = "rune@test-project.iam.gserviceaccount.com"
  image                     = "image-1"
}

mock_provider "null" {}

run "a_stopped_instance" {
  override_resource {
    target = google_compute_instance.this
    values = { network_interface = { access_config = { nat_ip = "" } } }
  }
  assert {
    condition     = output.public_ip == ""
    error_message = "The instance has an address, so this test shows nothing."
  }
}

run "plans_with_bootstrap" {
  command = plan
  variables {
    bootstrap = true
  }
}

run "refuses_bootstrap_without_a_public_address" {
  command = plan
  variables {
    bootstrap        = true
    assign_public_ip = false
  }
  expect_failures = [null_resource.bootstrap]
}
