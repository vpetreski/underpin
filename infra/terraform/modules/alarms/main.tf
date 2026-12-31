# What must wake somebody during this move. The filters turn log lines of the monolith into metrics, one JSON line per event:
#   {"event":"appetite.compared","carrier":"...","result":"equal|mismatch|timeout"}
#   {"event":"switch.moved","tenant":"...","carrier":"...","from":"...","to":"...","direction":"forward|back"}
#   {"event":"switch.position","tenant":"...","carrier":"...","position":"legacy|shadow|canary|service","proved":true}   every minute
# The CloudWatch add-on puts what a container wrote under `log_processed`.
variable "name" { type = string }
variable "log_group_name" { type = string }
variable "function_name" { type = string }
variable "kms_key_arn" { type = string }

locals {
  events = {
    mismatch = {
      pattern   = "{ $.log_processed.event = \"appetite.compared\" && $.log_processed.result = \"mismatch\" }"
      means     = "The service and the legacy code gave one applicant two answers."
      threshold = 1
      period    = 60
      missing   = "notBreaching"
    }
    timeout = {
      pattern   = "{ $.log_processed.event = \"appetite.compared\" && $.log_processed.result = \"timeout\" }"
      means     = "The service did not answer in time. Each one counts as a mismatch in the bound."
      threshold = 5
      period    = 300
      missing   = "notBreaching"
    }
    switch-back = {
      pattern   = "{ $.log_processed.event = \"switch.moved\" && $.log_processed.direction = \"back\" }"
      means     = "Somebody or something took a tenant and carrier one step back."
      threshold = 1
      period    = 60
      missing   = "notBreaching"
    }
    switch-unproved = {
      pattern   = "{ $.log_processed.event = \"switch.position\" && $.log_processed.proved IS FALSE && ($.log_processed.position = \"canary\" || $.log_processed.position = \"service\") }"
      means     = "The service answers real applicants without a valid certificate."
      threshold = 1
      period    = 60
      missing   = "notBreaching"
    }
    # Every other alarm here is quiet when the log stops. This one is not.
    switch-silent = {
      pattern   = "{ $.log_processed.event = \"switch.position\" }"
      means     = "No switch position for five minutes: the jobs or the log are down, and the other alarms are blind."
      threshold = 1
      period    = 300
      missing   = "breaching"
    }
  }

  function_metrics = {
    Errors    = "The appetite function failed."
    Throttles = "Lambda refused to run the appetite function."
  }
}

resource "aws_sns_topic" "this" {
  name              = "${var.name}-alarms"
  kms_master_key_id = var.kms_key_arn
}

resource "aws_cloudwatch_log_metric_filter" "this" {
  for_each = local.events

  name           = "${var.name}-${each.key}"
  log_group_name = var.log_group_name
  pattern        = each.value.pattern

  metric_transformation {
    namespace = var.name
    name      = each.key
    value     = "1"
  }
}

resource "aws_cloudwatch_metric_alarm" "event" {
  for_each = local.events

  alarm_name          = "${var.name}-${each.key}"
  alarm_description   = each.value.means
  namespace           = var.name
  metric_name         = aws_cloudwatch_log_metric_filter.this[each.key].metric_transformation[0].name
  statistic           = "Sum"
  period              = each.value.period
  evaluation_periods  = 1
  threshold           = each.value.threshold
  comparison_operator = each.value.missing == "breaching" ? "LessThanThreshold" : "GreaterThanOrEqualToThreshold"
  treat_missing_data  = each.value.missing
  alarm_actions       = [aws_sns_topic.this.arn]
}

resource "aws_cloudwatch_metric_alarm" "function" {
  for_each = local.function_metrics

  alarm_name          = "${var.name}-function-${lower(each.key)}"
  alarm_description   = each.value
  namespace           = "AWS/Lambda"
  metric_name         = each.key
  dimensions          = { FunctionName = var.function_name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]
}
