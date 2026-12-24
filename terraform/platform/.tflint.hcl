# Built-in ruleset only: tflint runs without downloading any plugin.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# The functional variables are declared before the releases and charts that
# consume them, which live in later files of this root.
rule "terraform_unused_declarations" {
  enabled = false
}
