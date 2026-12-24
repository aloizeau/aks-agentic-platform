# Built-in ruleset only: tflint runs without downloading any plugin.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
