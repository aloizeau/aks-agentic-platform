locals {
  # Unused until the modules consume them.
  # tflint-ignore: terraform_unused_declarations
  base = var.name_prefix
  # tflint-ignore: terraform_unused_declarations
  tags = var.tags

  # Built-in role definition GUIDs. We assign by GUID, not by name: Microsoft
  # renamed the Foundry roles (Azure AI User -> Foundry User) keeping the same
  # IDs, and explicitly recommends using the GUID while the rename rolls out.
  # tflint-ignore: terraform_unused_declarations
  role_ids = {
    # Cognitive Services User. Required rather than "Cognitive Services OpenAI
    # User" because the latter only grants access to OpenAI models and returns
    # 401 on Mistral, DeepSeek and other model families served by the same
    # Foundry account.
    cognitive_services_user   = "a97b65f3-24c7-4388-baec-2e87135dc908"
    log_analytics_reader      = "73c42c96-874c-492b-b04d-ab87d138a893"
    network_contributor       = "4d97b98b-1d4f-4787-a291-c67834d212e7"
    key_vault_secrets_user    = "4633458b-17de-408a-b874-0445c86b69e6"
    key_vault_secrets_officer = "b86a8fe4-44ce-4948-aee5-eccb2c155cd7"
  }
}
