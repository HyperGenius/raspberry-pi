# ---- 認証・秘密情報（terraform.tfvars か TF_VAR_* で渡す。値は Git に含めない）----
variable "grafana_url" {
  description = "Grafana Cloud のスタックの URL（https://<stack>.grafana.net。ブラウザで Grafana を開く URL で、Prometheus の送信先ではない）"
  type        = string
  sensitive   = true

  validation {
    condition = (
      can(regex("^https://[a-z0-9-]+\\.grafana\\.net/?$", var.grafana_url)) &&
      !can(regex("^https://(prometheus|logs|tempo|profiles|otlp-gateway)-", var.grafana_url))
    )
    error_message = "grafana_url は Grafana のスタックの URL（https://<stack>.grafana.net）にすること。Prometheus などの送信先（https://prometheus-prod-...grafana.net）ではない。"
  }
}

variable "grafana_auth" {
  description = "スタックのサービスアカウントのトークン（Terraform 専用。Alloy のトークンとは分ける）"
  type        = string
  sensitive   = true
}

variable "slack_webhook_url" {
  description = "通知を送る Slack チャンネルの Incoming Webhook の URL"
  type        = string
  sensitive   = true

  validation {
    condition     = startswith(var.slack_webhook_url, "https://hooks.slack.com/")
    error_message = "slack_webhook_url は Slack の Incoming Webhook の URL（https://hooks.slack.com/...）にすること。"
  }
}

# ---- メトリクス ----
variable "prometheus_data_source_name" {
  description = "Grafana Cloud の Prometheus のデータソース名。null ならスタックの URL から grafanacloud-<stack>-prom とする"
  type        = string
  default     = null
}

variable "job" {
  description = "メトリクスの job ラベル（roles/alloy の alloy_job）"
  type        = string
  default     = "integrations/node_exporter"
}

variable "instances" {
  description = "メトリクスが届かないことを検知するホスト（instance ラベル。roles/alloy を適用したホスト）"
  type        = list(string)
  default     = ["rpi-01"]

  validation {
    condition     = length(var.instances) > 0 && alltrue([for i in var.instances : can(regex("^[A-Za-z0-9._-]+$", i))])
    error_message = "instances は英数字・.・_・- のホスト名を 1 つ以上にすること。"
  }
}

# ---- 通知 ----
variable "repeat_interval" {
  description = "同じアラートを繰り返し通知する間隔"
  type        = string
  default     = "4h"

  validation {
    condition     = can(regex("^[0-9]+[smhdw]$", var.repeat_interval))
    error_message = "repeat_interval は数字 + s / m / h / d / w にすること（例: 4h）。"
  }
}

# ---- アラートのしきい値・継続時間（継続時間は数字 + s / m / h）----
variable "disk_free_percent" {
  description = "空き容量（%）がこの値を下回ったら通知する"
  type        = number
  default     = 10

  validation {
    condition     = var.disk_free_percent > 0 && var.disk_free_percent < 100
    error_message = "disk_free_percent は 0 より大きく 100 より小さくすること。"
  }
}

variable "disk_free_gib_overrides" {
  description = "マウント先ごとの空き容量（GiB）のしきい値。これを下回ったら、disk_free_percent のルールとは別に早めに通知する。既定の /mnt/data は録画の置き場所（約 20GB/日。PC が回収しないと、約 1.5 日分で埋まる前に気づく）"
  type        = map(number)
  default     = { "/mnt/data" = 30 }

  validation {
    condition = alltrue([
      for mount, gib in var.disk_free_gib_overrides :
      can(regex("^/[A-Za-z0-9_./-]*$", mount)) && gib > 0
    ])
    error_message = "disk_free_gib_overrides のキーは / で始まるマウント先（英数字・_ . / -）、値は 0 より大きくすること。"
  }
}

variable "disk_free_for" {
  description = "空き容量がしきい値を下回った状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.disk_free_for))
    error_message = "disk_free_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "cpu_temp_celsius" {
  description = "CPU の温度（℃）がこの値を超えたら通知する"
  type        = number
  default     = 75
}

variable "cpu_temp_for" {
  description = "CPU の温度がしきい値を超えた状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.cpu_temp_for))
    error_message = "cpu_temp_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "memory_available_percent" {
  description = "使えるメモリ（MemAvailable / MemTotal、%）がこの値を下回ったら通知する"
  type        = number
  default     = 10

  validation {
    condition     = var.memory_available_percent > 0 && var.memory_available_percent < 100
    error_message = "memory_available_percent は 0 より大きく 100 より小さくすること。"
  }
}

variable "memory_available_for" {
  description = "使えるメモリがしきい値を下回った状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.memory_available_for))
    error_message = "memory_available_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "no_metrics_for" {
  description = "メトリクスがこの時間届かなかったら通知する（Pi の停止・ネットワーク断・Alloy の停止）"
  type        = string
  default     = "10m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.no_metrics_for))
    error_message = "no_metrics_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "undervoltage_for" {
  description = "低電圧の警告がこの時間続いたら通知する（0s なら 1 回でも検知したら通知する）"
  type        = string
  default     = "0s"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.undervoltage_for))
    error_message = "undervoltage_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

# ---- マウント・サービス・コンテナ ----
variable "mount_points" {
  description = "マウントされているべきマウント先（ホストごと。roles/alloy の alloy_filesystem_mount_points と host_vars の usb_storage_devices にそろえる）"
  type        = map(list(string))
  default = {
    "rpi-01" = ["/", "/var/lib/docker", "/mnt/data", "/mnt/share"]
  }

  validation {
    condition = (
      length(flatten(values(var.mount_points))) > 0 &&
      alltrue([for h in keys(var.mount_points) : contains(var.instances, h)]) &&
      alltrue([for m in flatten(values(var.mount_points)) : can(regex("^/([A-Za-z0-9._/-]*[A-Za-z0-9._-])?$", m))])
    )
    error_message = "mount_points は instances のホストをキーにし、絶対パス（末尾の / なし）を 1 つ以上にすること。"
  }
}

variable "mount_missing_for" {
  description = "マウントされているべきマウント先のメトリクスがこの時間届かなかったら通知する（USB の切断・アンマウント）"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[mh]$", var.mount_missing_for))
    error_message = "mount_missing_for は数字 + m / h にすること（例: 5m）。"
  }
}

variable "readonly_for" {
  description = "マウント先が読み取り専用になった状態がこの時間続いたら通知する（0s なら 1 回でも検知したら通知する）"
  type        = string
  default     = "0s"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.readonly_for))
    error_message = "readonly_for は数字 + s / m / h にすること（例: 0s）。"
  }
}

variable "service_down_for" {
  description = "docker compose を起動する unit が inactive / failed の状態がこの時間続いたら通知する（起動中の activating は含めない）"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.service_down_for))
    error_message = "service_down_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "container_down_for" {
  description = "unit が active なのにコンテナが動いていない状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.container_down_for))
    error_message = "container_down_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "container_unhealthy_for" {
  description = "コンテナのヘルスチェックが unhealthy の状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.container_unhealthy_for))
    error_message = "container_unhealthy_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "container_restarts" {
  description = "コンテナが container_restarts_window の間にこの回数を超えて再起動したら通知する（restart ポリシーによる再起動）"
  type        = number
  default     = 2

  validation {
    condition     = var.container_restarts >= 0
    error_message = "container_restarts は 0 以上にすること。"
  }
}

variable "container_restarts_window" {
  description = "コンテナの再起動を数える期間"
  type        = string
  default     = "15m"

  validation {
    condition     = can(regex("^[0-9]+[mh]$", var.container_restarts_window))
    error_message = "container_restarts_window は数字 + m / h にすること（例: 15m）。"
  }
}

variable "container_metrics_stale_for" {
  description = "コンテナの状態（compose-metrics.timer が書き出すファイル）がこの時間更新されなかったら通知する"
  type        = string
  default     = "5m"

  # Pi が止まったときに「メトリクスが届かない」と重複しないよう、4 分以上にする（alerts.tf の container_metrics_stale_expr）
  validation {
    condition = (
      can(regex("^[0-9]+[mh]$", var.container_metrics_stale_for)) &&
      try(tonumber(regex("^[0-9]+", var.container_metrics_stale_for)) * (endswith(var.container_metrics_stale_for, "h") ? 3600 : 60) >= 240, false)
    )
    error_message = "container_metrics_stale_for は数字 + m / h で、4 分以上にすること（例: 5m）。"
  }
}

# ---- Copy-Recordings（Windows。scripts/Copy-Recordings.ps1 が書き出す copy_recordings_*）----
variable "copy_recordings_job" {
  description = "Copy-Recordings のメトリクスの job ラベル（windows/alloy/config.alloy.tmpl）"
  type        = string
  default     = "copy-recordings"
}

variable "copy_recordings_no_run_for" {
  description = "Copy-Recordings が終わってからこの時間経っても次の実行がなければ通知する（1 日 1 回の実行なら 26h）"
  type        = string
  default     = "26h"

  validation {
    condition     = can(regex("^[0-9]+[mh]$", var.copy_recordings_no_run_for))
    error_message = "copy_recordings_no_run_for は数字 + m / h にすること（例: 26h）。"
  }
}

variable "copy_recordings_no_success_for" {
  description = "Copy-Recordings の成功（終了コード 0）がこの時間ない場合に通知する（実行はされている場合。成功したことがない場合を含む）"
  type        = string
  default     = "48h"

  validation {
    condition     = can(regex("^[0-9]+[mh]$", var.copy_recordings_no_success_for))
    error_message = "copy_recordings_no_success_for は数字 + m / h にすること（例: 48h）。"
  }
}

variable "copy_recordings_failed_for" {
  description = "Copy-Recordings が失敗（auth / config / epgstation / failed / delete_stopped）で終わった状態がこの時間続いたら通知する（タスクスケジューラの再試行で成功すれば解決する）"
  type        = string
  default     = "30m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.copy_recordings_failed_for))
    error_message = "copy_recordings_failed_for は数字 + s / m / h にすること（例: 30m）。"
  }
}

# ---- Plex の視聴済みの削除（roles/plex の plex-cleanup が書き出す plex_cleanup_*）----
variable "plex_cleanup_no_run_for" {
  description = "plex-cleanup（毎日 1 回）の最後の実行からこの時間経っても次の実行がなければ通知する"
  type        = string
  default     = "30h"

  validation {
    condition     = can(regex("^[0-9]+[mh]$", var.plex_cleanup_no_run_for))
    error_message = "plex_cleanup_no_run_for は数字 + m / h にすること（例: 30h）。"
  }
}

variable "plex_cleanup_failed_for" {
  description = "plex-cleanup の最後の実行が失敗（Plex の API を読めない・削除できない）の状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.plex_cleanup_failed_for))
    error_message = "plex_cleanup_failed_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

# ---- 記事の要約（roles/article_summary の article-summary-metrics が書き出す article_summary_*）----
variable "article_summary_key_expiry_days" {
  description = "Claude の API キーの期限（article_summary_api_key_expires_on）までの日数がこの値を下回ったら通知する"
  type        = number
  default     = 7

  validation {
    condition     = var.article_summary_key_expiry_days > 0
    error_message = "article_summary_key_expiry_days は 0 より大きくすること。"
  }
}

variable "article_summary_failed_for" {
  description = "article-summary の最後の実行が失敗（API キーの拒否を含む）の状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.article_summary_failed_for))
    error_message = "article_summary_failed_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "article_summary_no_run_for" {
  description = "article-summary（毎日 1 回）の最後の実行からこの時間経っても次の実行がなければ通知する"
  type        = string
  default     = "30h"

  validation {
    condition     = can(regex("^[0-9]+[mh]$", var.article_summary_no_run_for))
    error_message = "article_summary_no_run_for は数字 + m / h にすること（例: 30h）。"
  }
}

# ---- msbs-next の定期バトル（roles/msbs_batch の msbs-batch-metrics が書き出す msbs_batch_*）----
variable "msbs_batch_failed_for" {
  description = "msbs-batch の最後の実行が失敗（タイムアウト・メモリ不足を含む）の状態がこの時間続いたら通知する"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[0-9]+[smh]$", var.msbs_batch_failed_for))
    error_message = "msbs_batch_failed_for は数字 + s / m / h にすること（例: 5m）。"
  }
}

variable "msbs_batch_no_success_for" {
  description = "msbs-batch（毎日 1 回）の最後の成功（または timer の有効化）からこの時間経っても成功しなければ通知する"
  type        = string
  default     = "30h"

  validation {
    condition     = can(regex("^[0-9]+[mh]$", var.msbs_batch_no_success_for))
    error_message = "msbs_batch_no_success_for は数字 + m / h にすること（例: 30h）。"
  }
}
