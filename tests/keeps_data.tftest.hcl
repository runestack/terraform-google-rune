# ignore_changes keeps Terraform from replacing an instance, and with it all data on
# it, when only what the first boot runs has changed.
#
# A mocked provider never plans a replacement, so these compare the values that
# would cause one. A comparison of the instance's id would always pass.

mock_provider "google" {}

variables {
  ssh_public_key        = "ssh-ed25519 AAAA test"
  service_account_email = "rune@test-project.iam.gserviceaccount.com"
  image                 = "image-1"
}

run "first_apply" {
}

run "a_new_version_keeps_the_instance" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.154"
    image        = "image-2"
  }
  assert {
    condition     = strcontains(local.user_data, "v0.0.1-dev.154")
    error_message = "The new version isn't in the new user data, so this test shows nothing."
  }
  assert {
    condition     = strcontains(google_compute_instance.this.metadata["user-data"], "v0.0.1-dev.153") && !strcontains(google_compute_instance.this.metadata["user-data"], "v0.0.1-dev.154")
    error_message = "New user data would replace the instance."
  }
  assert {
    condition     = google_compute_instance.this.boot_disk[0].initialize_params[0].image == "image-1"
    error_message = "A new image would replace the instance."
  }
}
