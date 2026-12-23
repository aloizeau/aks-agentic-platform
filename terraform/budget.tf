# -----------------------------------------------------------------------------
# Monthly budget with e-mail alerts. It warns, it stops nothing.
# Scope: the platform's resource group. The AKS nodes, their disks and the load
# balancer are billed in the node resource group (rg-<base>-nodes), which this
# budget does not see.
# -----------------------------------------------------------------------------

# Azure only accepts a start date in the current month when the budget is
# created, and changing it replaces the budget: the creation date is kept in the
# state, and taken again only if the resource group is replaced.
resource "time_static" "budget_start" {
  count = var.budget == null ? 0 : 1

  triggers = {
    resource_group_id = module.foundation.resource_group_id
  }
}

resource "azurerm_consumption_budget_resource_group" "platform" {
  count = var.budget == null ? 0 : 1

  name              = "budget-${local.base}"
  resource_group_id = module.foundation.resource_group_id
  amount            = var.budget.amount # billing currency of the subscription
  time_grain        = "Monthly"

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
