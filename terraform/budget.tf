# -----------------------------------------------------------------------------
# Monthly budget with e-mail alerts. It warns, it stops nothing.
# Scope: the subscription, filtered on the platform's two resource groups. The
# AKS nodes, their disks and the load balancer (most of the cost) are billed in
# the node resource group, which a budget on the main group would not see.
# Nothing else of the subscription is counted.
# -----------------------------------------------------------------------------

# Azure only accepts a start date in the current month when the budget is
# created, and changing it replaces the budget: the creation date is kept in the
# state, and taken again only if the budget moves to another name or subscription.
resource "time_static" "budget_start" {
  count = var.budget == null ? 0 : 1

  triggers = {
    name            = local.budget_name
    subscription_id = var.subscription_id
  }
}

resource "azurerm_consumption_budget_subscription" "platform" {
  count = var.budget == null ? 0 : 1

  name            = local.budget_name
  subscription_id = "/subscriptions/${var.subscription_id}"
  amount          = var.budget.amount # billing currency of the subscription
  time_grain      = "Monthly"

  filter {
    dimension {
      name   = "ResourceGroupName"
      values = [module.foundation.resource_group_name, local.node_resource_group_name]
    }
  }

  time_period {
    start_date = formatdate("YYYY-MM-01'T'00:00:00'Z'", time_static.budget_start[0].rfc3339)
  }

  dynamic "notification" {
    for_each = [
      { threshold = 50, type = "Actual" },
      { threshold = 80, type = "Actual" },
      { threshold = 100, type = "Forecasted" },
    ]
    content {
      threshold      = notification.value.threshold
      threshold_type = notification.value.type
      operator       = "GreaterThanOrEqualTo"
      contact_emails = var.budget.contact_emails
    }
  }
}
