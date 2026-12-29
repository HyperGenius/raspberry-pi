# アラートルール。各ルールは A（Prometheus の instant クエリ。現在の値）と B（A のしきい値）で判定する。
# summary にホスト名・マウント先・現在の値（$values.A）を入れ、Slack の通知文に出す（notification.tf）
locals {
  selector = "job=\"${var.job}\""

  # 停止を検知するホストごとの absent_over_time（届いていなければ instance ラベル付きで 1 を返す）
  no_metrics_expr = join(" or ", [
    for i in var.instances :
    "absent_over_time(node_uname_info{${local.selector},instance=\"${i}\"}[${var.no_metrics_for}])"
  ])

  # マウントされているべきマウント先ごとの absent_over_time（届いていなければ instance・mountpoint ラベル付きで 1 を返す）。
  # node_uname_info が同じ期間に届いているホストだけにする。どちらも同じ scrape のサンプルなので、Pi 全体が止まると
  # 両方が同時に期間から外れ、「メトリクスが届かない」と重複して発火しない
  mount_missing_expr = join(" or ", flatten([
    for i, mounts in var.mount_points : [
      for m in mounts :
      "(absent_over_time(node_filesystem_size_bytes{${local.selector},instance=\"${i}\",mountpoint=\"${m}\"}[${var.mount_missing_for}]) and on (instance) count_over_time(node_uname_info{${local.selector},instance=\"${i}\"}[${var.mount_missing_for}]))"
    ]
  ]))

  # unit が active のコンテナだけを見る（unit が止まっているときは「サービスの停止」で通知し、起動中は待つ）
  container_down_expr = "compose_container_up{${local.selector}} and on (instance, unit) label_replace(node_systemd_unit_state{${local.selector},state=\"active\"} == 1, \"unit\", \"$1\", \"name\", \"(.+)\")"

  # compose-metrics.timer が書き出すファイルが更新されていない秒数（または textfile の読み込みの失敗）。
  # Pi が止まったときに「メトリクスが届かない」と重複しないよう、最新の値は 2 分以内のものだけを使う
  # （その間の秒数は 2 分 + timer の間隔までなので、container_metrics_stale_for は 4 分以上にする）
  container_metrics_stale_seconds = tonumber(regex("^[0-9]+", var.container_metrics_stale_for)) * (endswith(var.container_metrics_stale_for, "h") ? 3600 : 60)
  container_metrics_stale_expr    = "(time() - max by (instance) (max_over_time(node_textfile_mtime_seconds{${local.selector}}[2m]))) > ${local.container_metrics_stale_seconds} or max by (instance) (node_textfile_scrape_error{${local.selector}})"

  # Copy-Recordings（Windows）。メトリクスの instance は PC 名なので、ホストの一覧は持たず、届いているものを対象にする
  copy_selector           = "job=\"${var.copy_recordings_job}\""
  copy_no_run_seconds     = tonumber(regex("^[0-9]+", var.copy_recordings_no_run_for)) * (endswith(var.copy_recordings_no_run_for, "h") ? 3600 : 60)
  copy_no_success_seconds = tonumber(regex("^[0-9]+", var.copy_recordings_no_success_for)) * (endswith(var.copy_recordings_no_success_for, "h") ? 3600 : 60)

  # 最後の実行・成功からの経過秒数。max_over_time(7d) で、Alloy が止まって系列が消えた後も判定を続ける
  # （5 分を過ぎると instant クエリには出なくなるため）。7d は copy_recordings_no_*_for より長くすること
  copy_since_run_expr     = "time() - max by (instance) (max_over_time(copy_recordings_last_run_timestamp_seconds{${local.copy_selector}}[7d]))"
  copy_since_success_expr = "time() - max by (instance) (max_over_time(copy_recordings_last_success_timestamp_seconds{${local.copy_selector}}[7d]))"

  # Plex の視聴済みの削除（roles/plex の plex-cleanup が textfile に書く plex_cleanup_*。job は Pi の alloy_job）。
  # 最後の実行からの経過秒数。max_over_time(7d) で、Pi の再起動（textfile は tmpfs）で系列が消えた後も判定を続ける
  # （7d は plex_cleanup_no_run_for より長くすること）
  plex_cleanup_no_run_seconds = tonumber(regex("^[0-9]+", var.plex_cleanup_no_run_for)) * (endswith(var.plex_cleanup_no_run_for, "h") ? 3600 : 60)
  plex_cleanup_since_run_expr = "time() - max by (instance) (max_over_time(plex_cleanup_last_run_timestamp_seconds{${local.selector}}[7d]))"

  # 記事の要約（roles/article_summary の article-summary-metrics が textfile に書く article_summary_*）。
  # 7d は article_summary_no_run_for より長くすること。キーの期限は早い日付にも直せるので、最大ではなく最後の値を使う。0 は期限なし
  article_summary_no_run_seconds   = tonumber(regex("^[0-9]+", var.article_summary_no_run_for)) * (endswith(var.article_summary_no_run_for, "h") ? 3600 : 60)
  article_summary_since_run_expr   = "time() - max by (instance) (max_over_time(article_summary_last_run_timestamp_seconds{${local.selector}}[7d]))"
  article_summary_key_days_expr    = "(max by (instance) (last_over_time(article_summary_api_key_expires_timestamp_seconds{${local.selector}}[7d]) > 0) - time()) / 86400"
  article_summary_auth_error_expr  = "max by (instance) (article_summary_last_auth_error{${local.selector}})"
  article_summary_other_error_expr = "max by (instance) (1 - article_summary_last_success{${local.selector}}) unless on (instance) (${local.article_summary_auth_error_expr} == 1)"

  # msbs-next の定期バトル（roles/msbs_batch の msbs-batch-metrics が textfile に書く msbs_batch_*）。
  # msbs_batch_timer_enabled_timestamp_seconds は timer を有効にした時刻で、msbs_batch_timer_enabled: false で止めると 0 になる。
  # 0 の間はどちらのルールも出さない。Pi の再起動（textfile は tmpfs）の後も判定を続けるよう、7d の最後の値を見る
  # （7d は msbs_batch_no_success_for より長くすること）
  msbs_batch_no_success_seconds = tonumber(regex("^[0-9]+", var.msbs_batch_no_success_for)) * (endswith(var.msbs_batch_no_success_for, "h") ? 3600 : 60)
  msbs_batch_timer_expr         = "max by (instance) (last_over_time(msbs_batch_timer_enabled_timestamp_seconds{${local.selector}}[7d]))"
  msbs_batch_failed_expr        = "max by (instance) (1 - msbs_batch_last_success{${local.selector}}) and on (instance) (${local.msbs_batch_timer_expr} > 0)"
  # 最後の成功と timer を有効にした時刻の、遅いほうからの経過秒数。有効にした直後に古い成功の時刻で通知せず、
  # 一度も成功していない場合も検知する。label_replace は、or が同じラベルの系列を捨てないようにするため
  msbs_batch_since_success_expr = "time() - max by (instance) (label_replace(max_over_time(msbs_batch_last_success_timestamp_seconds{${local.selector}}[7d]), \"since\", \"success\", \"\", \"\") or ${local.msbs_batch_timer_expr})"
  # 最後の実行が失敗している間は「失敗」のルールで通知するので、重複させない
  msbs_batch_no_success_expr = "(${local.msbs_batch_since_success_expr}) and on (instance) (${local.msbs_batch_timer_expr} > 0) unless on (instance) (msbs_batch_last_success{${local.selector}} == 0)"

  rules = [
    {
      name      = "空き容量の不足"
      expr      = "100 * node_filesystem_avail_bytes{${local.selector}} / node_filesystem_size_bytes{${local.selector}}"
      evaluator = "lt"
      threshold = var.disk_free_percent
      for       = var.disk_free_for
      panel     = "disk"
      summary   = "{{ $labels.instance }} の {{ $labels.mountpoint }} の空き容量: {{ printf \"%.1f\" $values.A.Value }}%（しきい値: ${var.disk_free_percent}% 未満）"
    },
    {
      name      = "CPU の高温"
      expr      = "node_thermal_zone_temp{${local.selector},type=\"cpu-thermal\"}"
      evaluator = "gt"
      threshold = var.cpu_temp_celsius
      for       = var.cpu_temp_for
      panel     = "cpu_temp"
      summary   = "{{ $labels.instance }} の CPU の温度: {{ printf \"%.1f\" $values.A.Value }}℃（しきい値: ${var.cpu_temp_celsius}℃ 超が ${var.cpu_temp_for}）"
    },
    {
      name      = "メモリの不足"
      expr      = "100 * node_memory_MemAvailable_bytes{${local.selector}} / node_memory_MemTotal_bytes{${local.selector}}"
      evaluator = "lt"
      threshold = var.memory_available_percent
      for       = var.memory_available_for
      panel     = "memory"
      summary   = "{{ $labels.instance }} の使えるメモリ: {{ printf \"%.1f\" $values.A.Value }}%（しきい値: ${var.memory_available_percent}% 未満が ${var.memory_available_for}）"
    },
    {
      name      = "メトリクスが届かない"
      expr      = local.no_metrics_expr
      evaluator = "gt"
      threshold = 0
      for       = "0s"
      panel     = "cpu"
      summary   = "{{ $labels.instance }} のメトリクスが ${var.no_metrics_for} 届いていない（Pi の停止・ネットワーク断・Alloy の停止）"
    },
    {
      # rpi_volt（hwmon）の低電圧の警告。1 で低電圧（電源の容量不足でスロットリングされる）
      name      = "低電圧"
      expr      = "node_hwmon_in_lcrit_alarm_volts{${local.selector},chip=\"soc:firmware_raspberrypi_hwmon\"}"
      evaluator = "gt"
      threshold = 0
      for       = var.undervoltage_for
      panel     = "undervoltage"
      summary   = "{{ $labels.instance }} で低電圧を検知した（電源・ケーブルを確認する）"
    },
    {
      name      = "マウントされていない"
      expr      = local.mount_missing_expr
      evaluator = "gt"
      threshold = 0
      for       = "0s"
      panel     = "mount"
      summary   = "{{ $labels.instance }} の {{ $labels.mountpoint }} がマウントされていない（${var.mount_missing_for} 以上。USB の切断など。dmesg・findmnt を確認する）"
    },
    {
      # ext4 は I/O エラーで読み取り専用に切り替わる（USB が切断される直前など）
      name      = "読み取り専用のマウント"
      expr      = "node_filesystem_readonly{${local.selector}}"
      evaluator = "gt"
      threshold = 0
      for       = var.readonly_for
      panel     = "mount"
      summary   = "{{ $labels.instance }} の {{ $labels.mountpoint }} が読み取り専用になっている（I/O エラーの可能性。dmesg を確認する）"
    },
    {
      # roles/alloy の alloy_compose_units（sftpgo.service など）。USB のアンマウントでも止まる（RequiresMountsFor）
      name      = "サービスの停止"
      expr      = "node_systemd_unit_state{${local.selector},state=~\"inactive|failed\"}"
      evaluator = "gt"
      threshold = 0
      for       = var.service_down_for
      panel     = "service"
      summary   = "{{ $labels.instance }} の {{ $labels.name }} が {{ $labels.state }} になっている（${var.service_down_for} 以上）"
    },
    {
      name      = "コンテナの停止"
      expr      = local.container_down_expr
      evaluator = "lt"
      threshold = 1
      for       = var.container_down_for
      panel     = "container"
      summary   = "{{ $labels.instance }} のコンテナ {{ $labels.container }}（{{ $labels.unit }}）が動いていない（${var.container_down_for} 以上）"
    },
    {
      name      = "コンテナの異常"
      expr      = "compose_container_unhealthy{${local.selector}}"
      evaluator = "gt"
      threshold = 0
      for       = var.container_unhealthy_for
      panel     = "container"
      summary   = "{{ $labels.instance }} のコンテナ {{ $labels.container }}（{{ $labels.unit }}）のヘルスチェックが unhealthy（${var.container_unhealthy_for} 以上）"
    },
    {
      # 再起動の回数（RestartCount）が変わった回数。scrape の間に複数回再起動すると 1 回と数える
      name      = "コンテナの再起動の繰り返し"
      expr      = "changes(compose_container_restart_count{${local.selector}}[${var.container_restarts_window}])"
      evaluator = "gt"
      threshold = var.container_restarts
      for       = "0s"
      panel     = "container"
      summary   = "{{ $labels.instance }} のコンテナ {{ $labels.container }}（{{ $labels.unit }}）が ${var.container_restarts_window} に {{ printf \"%.0f\" $values.A.Value }} 回再起動した（しきい値: ${var.container_restarts} 回超）"
    },
    {
      name      = "コンテナの状態を取得できない"
      expr      = local.container_metrics_stale_expr
      evaluator = "gt"
      threshold = 0
      for       = "0s"
      panel     = "container"
      summary   = "{{ $labels.instance }} のコンテナの状態が更新されていない（journalctl -u compose-metrics.service を確認する）"
    },
    {
      # plex-cleanup.timer が毎日実行する。止まっている・Pi が止まっていた場合に気づく（一度も実行されていなければ系列がなく、検知できない）
      name      = "Plex の視聴済み削除が実行されていない"
      expr      = local.plex_cleanup_since_run_expr
      evaluator = "gt"
      threshold = local.plex_cleanup_no_run_seconds
      for       = "0s"
      panel     = "container"
      summary   = "{{ $labels.instance }} の Plex の視聴済み削除（plex-cleanup）の最後の実行から {{ humanizeDuration $values.A.Value }} 経っている（しきい値: ${var.plex_cleanup_no_run_for}。systemctl status plex-cleanup.timer を確認する）"
    },
    {
      # Plex の API を読めない、またはファイルを削除できなかった。次の実行で成功するまで続く（1 日 1 回の実行）
      name      = "Plex の視聴済み削除の失敗"
      expr      = "max by (instance) (1 - plex_cleanup_last_success{${local.selector}})"
      evaluator = "gt"
      threshold = 0
      for       = var.plex_cleanup_failed_for
      panel     = "container"
      summary   = "{{ $labels.instance }} の Plex の視聴済み削除（plex-cleanup）が失敗した（journalctl -u plex-cleanup を確認する。Plex が起動していない・ライブラリを削除できない可能性）"
    },
    {
      # 期限の日付は手で書く（article_summary_api_key_expires_on）。直し忘れても、切れた後は下の 401 のルールで気づく
      name      = "Claude の API キーの期限"
      expr      = local.article_summary_key_days_expr
      evaluator = "lt"
      threshold = var.article_summary_key_expiry_days
      for       = "0s"
      panel     = "container"
      summary   = "{{ $labels.instance }} の記事の要約に使う Claude の API キーの期限まで {{ printf \"%.1f\" $values.A.Value }} 日（負なら期限切れ。しきい値: ${var.article_summary_key_expiry_days} 日未満）。docs/guide/rss.md の「API キーの更新」に従って更新し、期限の日付も直す"
    },
    {
      # 401。次の実行で成功するまで続く（1 日 1 回の実行）
      name      = "Claude の API キーが無効"
      expr      = local.article_summary_auth_error_expr
      evaluator = "gt"
      threshold = 0
      for       = var.article_summary_failed_for
      panel     = "container"
      summary   = "{{ $labels.instance }} の記事の要約（article-summary）で、Claude の API キーが拒否された（401。期限切れか失効）。docs/guide/rss.md の「API キーの更新」に従ってキーを更新する"
    },
    {
      # 401 以外の失敗。401 は上のルールで通知するので、重複させない
      name      = "記事の要約の失敗"
      expr      = local.article_summary_other_error_expr
      evaluator = "gt"
      threshold = 0
      for       = var.article_summary_failed_for
      panel     = "container"
      summary   = "{{ $labels.instance }} の記事の要約（article-summary）が失敗した（journalctl -u article-summary を確認する。残高の不足・API の障害・ネットワーク・Docker の可能性）"
    },
    {
      # article-summary.timer が毎日実行する。止まると、キーの期限も更新されない（一度も実行されていなければ検知できない）
      name      = "記事の要約が実行されていない"
      expr      = local.article_summary_since_run_expr
      evaluator = "gt"
      threshold = local.article_summary_no_run_seconds
      for       = "0s"
      panel     = "container"
      summary   = "{{ $labels.instance }} の記事の要約（article-summary）の最後の実行から {{ humanizeDuration $values.A.Value }} 経っている（しきい値: ${var.article_summary_no_run_for}。systemctl status article-summary.timer を確認する）"
    },
    {
      # タイムアウト・メモリ不足を含む。次の実行で成功するまで続く（1 日 1 回の実行）
      name      = "定期バトルの失敗"
      expr      = local.msbs_batch_failed_expr
      evaluator = "gt"
      threshold = 0
      for       = var.msbs_batch_failed_for
      panel     = "container"
      summary   = "{{ $labels.instance }} の msbs-next の定期バトル（msbs-batch）が失敗した（journalctl -u msbs-batch を確認する。ログは再起動で消える）。docs/guide/msbs-batch.md の「失敗したとき」に従って直し、実行し直す"
    },
    {
      # msbs-batch.timer が毎日実行する。timer や Pi が止まっていた場合に気づく（msbs_batch_timer_enabled: false で止めている間は出さない）
      name      = "定期バトルが成功していない"
      expr      = local.msbs_batch_no_success_expr
      evaluator = "gt"
      threshold = local.msbs_batch_no_success_seconds
      for       = "0s"
      panel     = "container"
      summary   = "{{ $labels.instance }} の msbs-next の定期バトル（msbs-batch）が {{ humanizeDuration $values.A.Value }} 成功していない（しきい値: ${var.msbs_batch_no_success_for}。systemctl status msbs-batch.timer を確認する）"
    },
    {
      # 実行されていない（タスクスケジューラの停止・PC の停止・Alloy の停止など）
      name      = "Copy-Recordings が実行されていない"
      expr      = local.copy_since_run_expr
      evaluator = "gt"
      threshold = local.copy_no_run_seconds
      for       = "0s"
      panel     = "copy"
      summary   = "{{ $labels.instance }} の Copy-Recordings の最後の実行から {{ humanizeDuration $values.A.Value }} 経っている（しきい値: ${var.copy_recordings_no_run_for}。タスクスケジューラ・Alloy を確認する）"
    },
    {
      # 実行はされているのに成功していない。実行されていないときは上のルールで通知するため、重複させない
      # （成功したことがない場合は、経過秒数が現在の時刻になるので発火する）
      name      = "Copy-Recordings の成功が続いていない"
      expr      = "(${local.copy_since_success_expr}) and on (instance) ((${local.copy_since_run_expr}) <= ${local.copy_no_run_seconds})"
      evaluator = "gt"
      threshold = local.copy_no_success_seconds
      for       = "0s"
      panel     = "copy"
      summary   = "{{ $labels.instance }} の Copy-Recordings の最後の成功から {{ humanizeDuration $values.A.Value }} 経っている（しきい値: ${var.copy_recordings_no_success_for}。ログの ERROR を確認する）"
    },
    {
      # recording（録画中でスキップ）と ok は異常ではない
      name      = "Copy-Recordings の失敗"
      expr      = "max by (instance, reason) (copy_recordings_exit_reason{${local.copy_selector},reason=~\"config|epgstation|auth|failed|delete_stopped\"})"
      evaluator = "gt"
      threshold = 0
      for       = var.copy_recordings_failed_for
      panel     = "copy"
      summary   = "{{ $labels.instance }} の Copy-Recordings が失敗した（reason: {{ $labels.reason }}。${var.copy_recordings_failed_for} 以上。ログを確認する）"
    },
  ]
}

# マウント先ごとの「空き容量（GiB）」のルール。割合（disk_free_percent）は容量の大きさで意味が変わるので、
# 録画の置き場所（/mnt/data）のように「あと何日分か」で決めたいものは、GiB で早めに通知する（割合のルールも残る）
locals {
  disk_free_gib_rules = [
    for mount, gib in var.disk_free_gib_overrides : {
      name      = "空き容量の不足（${mount}、GiB）"
      expr      = "node_filesystem_avail_bytes{${local.selector},mountpoint=\"${mount}\"} / 1024 / 1024 / 1024"
      evaluator = "lt"
      threshold = gib
      for       = var.disk_free_for
      panel     = "disk"
      summary   = "{{ $labels.instance }} の ${mount} の空き容量: {{ printf \"%.1f\" $values.A.Value }} GiB（しきい値: ${gib} GiB 未満。録画の回収（Copy-Recordings）が止まっていないか確認する）"
    }
  ]
}

resource "grafana_rule_group" "raspberry_pi" {
  name             = "Raspberry Pi"
  folder_uid       = grafana_folder.raspberry_pi.uid
  interval_seconds = 60 # roles/alloy の alloy_scrape_interval に合わせる

  dynamic "rule" {
    for_each = concat(local.rules, local.disk_free_gib_rules)

    content {
      name      = rule.value.name
      condition = "B"
      for       = rule.value.for

      # 届かないことは「メトリクスが届かない」で通知するため、ほかのルールではデータがなくても通知しない
      no_data_state  = "OK"
      exec_err_state = "Error"

      annotations = {
        summary          = rule.value.summary
        __dashboardUid__ = grafana_dashboard.raspberry_pi.uid
        __panelId__      = tostring(local.panel_ids[rule.value.panel])
      }

      data {
        ref_id         = "A"
        datasource_uid = data.grafana_data_source.prometheus.uid

        relative_time_range {
          from = 600
          to   = 0
        }

        model = jsonencode({
          refId   = "A"
          expr    = rule.value.expr
          instant = true
          range   = false
        })
      }

      data {
        ref_id         = "B"
        datasource_uid = "__expr__"

        relative_time_range {
          from = 0
          to   = 0
        }

        model = jsonencode({
          refId      = "B"
          type       = "threshold"
          expression = "A"
          datasource = { type = "__expr__", uid = "__expr__" }
          conditions = [{
            evaluator = { type = rule.value.evaluator, params = [rule.value.threshold] }
          }]
        })
      }
    }
  }
}
