# MySQL DBA Health Check

> **Command**: `/mysql-dba:health-check`
> **Purpose**: 整合 mysqld_exporter、node_exporter、ELK slow log、Qland SHOW VARIABLES，產出 MySQL 效能診斷報告與優化建議
> **Scope**: 一個環境下的所有 MySQL 實例（可選定單台深入分析，預設時間區間 2h）

---

## 環境對照表

> ⚙️ **填入說明**：將下表各 `PLACEHOLDER_*` 替換為你的實際環境資訊。
> - `sitegroup` 欄位需與 `scripts/elk-slowlog.sh` 的 case 識別碼一致
> - `mysql_data_mount` 為 MySQL 資料磁碟實際 mount point（用於磁碟使用率查詢）
> - `qland_env` 為 Qland 環境代碼，對應 `qland-query.py --list-envs` 列出的名稱

| 環境代碼 | Prometheus URL | ELK sitegroup | MySQL 資料 mount | Qland env |
|----------|---------------|---------------|-----------------|-----------|
| `env1-uat` | `PLACEHOLDER_ENV1_UAT_PROMETHEUS_URL` | `env1-uat` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_QLAND_ENV1_UAT` |
| `env1-prd` | `PLACEHOLDER_ENV1_PRD_PROMETHEUS_URL` | `env1-prd` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_QLAND_ENV1_PRD` |
| `env2-uat` | `PLACEHOLDER_ENV2_UAT_PROMETHEUS_URL` | `env2-uat` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_QLAND_ENV2_UAT` |
| `env2-prd` | `PLACEHOLDER_ENV2_PRD_PROMETHEUS_URL` | `env2-prd` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_QLAND_ENV2_PRD` |

---

## 確認查詢參數

從使用者訊息中取得以下參數，缺少必填的要詢問：

| 參數 | 必填 | 說明 | 預設值 | 範例 |
|------|------|------|--------|------|
| env | 是 | 環境代碼 | — | `env1-uat`、`env1-prd`、`env2-uat`、`env2-prd` |
| instance | 否 | 指定單台 DB IP（不填則查整個環境所有實例） | 全部 | `10.0.0.1` |
| range | 否 | 回溯時間區間 | `2h` | `1h`、`6h`、`1d` |

根據 `env` 從環境對照表解析 `{prometheus_url}`、`{elk_sitegroup}`、`{mysql_data_mount}`、`{qland_env}`。

**時間範圍計算**：
- Prometheus 伺服器時區為 **UTC+0**，`now` 即 UTC 時間
- `{end_time_utc}` = 執行當下的 UTC 時間；`{end_time}` = end_time_utc + 8 小時（轉 GMT+8 顯示）
- `{start_time}` = end_time 往前推 `{range}`（例：range=1h → 減 1 小時；range=1d → 減 24 小時）
- 報告 header 顯示 GMT+8 時間並標注時區；Prometheus / ELK 查詢仍以 `now` / `now-{range}` 為準

**instance 參數處理邏輯**：
- 未指定 → Prometheus PromQL **不加 instance 過濾**，結果會依實例分列顯示
- 有指定（如 `10.0.0.1`）→ PromQL 加 `{instance=~"10.0.0.1(:.*)?"}` 過濾（兼容有 port 與無 port 兩種 label 格式）；Phase 4 透過 Qland 查詢指定 server 的 SHOW VARIABLES

> **Instance Label 格式說明**：不同 Prometheus 部署方式，instance label 可能是純 IP（`10.0.0.1`）
> 或帶 port（`10.0.0.1:9104`）。此 regex `{instance=~"IP(:.*)?"}` 可同時匹配兩種格式。
> 若查詢無資料，請先用無過濾的 PromQL 確認實際 instance label 格式。

---

## 執行步驟

### Phase 1：mysqld_exporter 指標（Prometheus）

> 所有 Prometheus 查詢一律使用 `WebFetch` 工具呼叫 HTTP API，不使用瀏覽器。
> API 格式：`{prometheus_url}/api/v1/query?query={URL_ENCODED_PromQL}`

**WebFetch prompt 範本**（要求只輸出表格，避免模型附加摘要消耗 context）：

```
Parse the Prometheus API JSON response. For each result in data.result,
extract the "instance" label and the value (second element of the "value" array, rounded to 2 decimal places).
Output ONLY a markdown table with columns: instance, value.
Do not include any summary or commentary.
If there are no results, output only: "No data".
```

平行查詢以下 8 個 mysqld_exporter 指標。
PromQL 中的 `{INSTANCE_FILTER}` 規則：
- 未指定 instance → 留空（不加 label selector）
- 已指定 instance → 替換為 `{instance=~"10.0.0.1(:.*)?"}`

| # | 指標名稱 | PromQL | 說明 |
|---|---------|--------|------|
| 1 | Threads Running（當前） | `mysql_global_status_threads_running{INSTANCE_FILTER}` | 各實例當前執行中的查詢數 |
| 2 | Threads Running（峰值） | `max_over_time(mysql_global_status_threads_running{INSTANCE_FILTER}[{range}])` | 各實例回溯期間峰值 |
| 3 | Slow Queries（累計） | `increase(mysql_global_status_slow_queries{INSTANCE_FILTER}[{range}])` | 各實例回溯期間慢查詢增量 |
| 4 | Connection Usage（%） | `mysql_global_status_threads_connected{INSTANCE_FILTER} / mysql_global_variables_max_connections{INSTANCE_FILTER} * 100` | 各實例連線使用率 |
| 5 | Buffer Pool Hit Rate（%） | `(1 - rate(mysql_global_status_innodb_buffer_pool_reads{INSTANCE_FILTER}[5m]) / rate(mysql_global_status_innodb_buffer_pool_read_requests{INSTANCE_FILTER}[5m])) * 100` | 各實例 InnoDB buffer pool 命中率 |
| 6 | Row Lock Waits（累計） | `increase(mysql_global_status_innodb_row_lock_waits{INSTANCE_FILTER}[{range}])` | 各實例行鎖等待次數 |
| 7 | Row Lock Time Avg（秒） | `max_over_time(mysql_global_status_innodb_row_lock_time_avg{INSTANCE_FILTER}[{range}]) / 1000` | 各實例峰值平均行鎖等待時間 |
| 8 | QPS | `rate(mysql_global_status_questions{INSTANCE_FILTER}[5m])` | 各實例每秒查詢數 |

---

### Phase 2：node_exporter 指標（Prometheus）

同樣套用 `{INSTANCE_FILTER}` 邏輯（node_exporter instance label 格式通常與 mysqld_exporter 一致）：
- 未指定 → 不過濾
- 已指定 `10.0.0.1` → 加 `{instance=~"10.0.0.1(:.*)?"}`

**基礎資源指標**

| # | 指標名稱 | PromQL | 說明 |
|---|---------|--------|------|
| 1 | CPU Total（%） | `100 - avg by (instance) (rate(node_cpu_seconds_total{INSTANCE_FILTER,mode="idle"}[5m])) * 100` | 各實例整體 CPU 使用率 |
| 2 | CPU User（%） | `avg by (instance) (rate(node_cpu_seconds_total{INSTANCE_FILTER,mode="user"}[5m])) * 100` | 使用者空間（MySQL query 執行消耗）|
| 3 | CPU System（%） | `avg by (instance) (rate(node_cpu_seconds_total{INSTANCE_FILTER,mode="system"}[5m])) * 100` | 核心空間（syscall / file I/O overhead）|
| 4 | CPU IOWait（%） | `avg by (instance) (rate(node_cpu_seconds_total{INSTANCE_FILTER,mode="iowait"}[5m])) * 100` | 等待磁碟 I/O，高代表 Disk 為瓶頸 |
| 5 | CPU Steal（%） | `avg by (instance) (rate(node_cpu_seconds_total{INSTANCE_FILTER,mode="steal"}[5m])) * 100` | 被 Hypervisor 搶佔（VM 特有，> 5% 需關注）|
| 6 | CPU SoftIRQ（%） | `avg by (instance) (rate(node_cpu_seconds_total{INSTANCE_FILTER,mode="softirq"}[5m])) * 100` | 軟中斷（高網路流量或 NIC 壓力時升高）|
| 7 | Memory 使用率（%） | `(1 - node_memory_MemAvailable_bytes{INSTANCE_FILTER} / node_memory_MemTotal_bytes{INSTANCE_FILTER}) * 100` | 各實例記憶體使用率 |
| 8 | Disk Read（MB/s） | `rate(node_disk_read_bytes_total{INSTANCE_FILTER}[5m]) / 1024 / 1024` | 各實例磁碟讀取速率 |
| 9 | Disk Write（MB/s） | `rate(node_disk_written_bytes_total{INSTANCE_FILTER}[5m]) / 1024 / 1024` | 各實例磁碟寫入速率 |
| 10 | Disk 使用率（%） | `(1 - node_filesystem_avail_bytes{INSTANCE_FILTER,mountpoint=~"{mysql_data_mount}"} / node_filesystem_size_bytes{INSTANCE_FILTER,mountpoint=~"{mysql_data_mount}"}) * 100` | 各實例 MySQL 資料目錄使用率 |

> **Disk 使用率說明**：若查詢無資料，請先查詢 `node_filesystem_avail_bytes{instance=~"IP"}` 確認實際 mountpoint，
> 再填入正確的 `{mysql_data_mount}`（MySQL 資料目錄的實際 mount point，不一定是 datadir 本身）。

**Disk 效能指標（IOPS / Queue / Latency）**

| # | 指標名稱 | PromQL | 說明 |
|---|---------|--------|------|
| 11 | Read IOPS（當前） | `rate(node_disk_reads_completed_total{INSTANCE_FILTER}[5m])` | 各實例每秒讀取次數 |
| 12 | Write IOPS（當前） | `rate(node_disk_writes_completed_total{INSTANCE_FILTER}[5m])` | 各實例每秒寫入次數 |
| 13 | Read IOPS（峰值） | `max_over_time(rate(node_disk_reads_completed_total{INSTANCE_FILTER}[5m])[{range}:5m])` | 各實例回溯期間讀取 IOPS 峰值 |
| 14 | Write IOPS（峰值） | `max_over_time(rate(node_disk_writes_completed_total{INSTANCE_FILTER}[5m])[{range}:5m])` | 各實例回溯期間寫入 IOPS 峰值 |
| 15 | Disk Busy %（當前） | `rate(node_disk_io_time_seconds_total{INSTANCE_FILTER}[5m]) * 100` | 磁碟忙碌時間佔比，> 80% 代表飽和 |
| 16 | Disk Busy %（峰值） | `max_over_time(rate(node_disk_io_time_seconds_total{INSTANCE_FILTER}[5m])[{range}:5m]) * 100` | 各實例回溯期間 Disk Busy 峰值 |
| 17 | IO Queue Depth（當前） | `rate(node_disk_io_time_weighted_seconds_total{INSTANCE_FILTER}[5m])` | 平均 IO 排隊深度，> 1 代表有積壓 |
| 18 | IO Queue Depth（峰值） | `max_over_time(rate(node_disk_io_time_weighted_seconds_total{INSTANCE_FILTER}[5m])[{range}:5m])` | 各實例回溯期間 Queue Depth 峰值 |
| 19 | Read Latency（ms） | `rate(node_disk_read_time_seconds_total{INSTANCE_FILTER}[5m]) / rate(node_disk_reads_completed_total{INSTANCE_FILTER}[5m]) * 1000` | 平均讀取延遲，SSD < 1ms，HDD < 10ms |
| 20 | Write Latency（ms） | `rate(node_disk_write_time_seconds_total{INSTANCE_FILTER}[5m]) / rate(node_disk_writes_completed_total{INSTANCE_FILTER}[5m]) * 1000` | 平均寫入延遲 |

**機器規格指標**

| # | 指標名稱 | PromQL | 說明 |
|---|---------|--------|------|
| 21 | RAM 總量（GB） | `node_memory_MemTotal_bytes{INSTANCE_FILTER} / 1024 / 1024 / 1024` | 各實例實體記憶體總量 |
| 22 | CPU 核心數 | `count by (instance) (node_cpu_seconds_total{INSTANCE_FILTER,mode="idle"})` | 各實例邏輯 CPU 核心數 |
| 23 | 磁碟類型 | `node_disk_rotational{INSTANCE_FILTER}` | 0 = SSD/NVMe，1 = HDD（依 device 分列）|
| 24 | 磁碟容量（GB） | `node_filesystem_size_bytes{INSTANCE_FILTER,fstype!~"tmpfs\|devtmpfs"} / 1024 / 1024 / 1024` | 各 mount point 總容量 |
| 25 | 網路速度（Gbps） | `node_network_speed_bytes{INSTANCE_FILTER,device!~"lo"} * 8 / 1000 / 1000 / 1000` | 各實例網路介面速度 |

---

### Phase 3：ELK Slow Log 查詢（自定義 pipeline 格式）

> **資料來源**：自定義 filebeat pipeline，欄位說明：
> - `mysql_log_type: "mysql_slow"` — slow log 識別欄位
> - `execute_time` — 執行時間（秒，數值型）
> - `mysql_source_host` — 來源 DB 主機名稱（用於多實例區分）
> - `sp_name` / `args` — SP 名稱與參數
> - `message` — raw slow log 原文（含 Rows_examined / Rows_sent / Lock_time）
> - `host.ip` — DB server IP（陣列型別，term query 可直接過濾）
>
> **多實例說明**：`mysql_source_host` 欄位天然區分來源；
> 若有指定 instance，在 filter 中加 `{"term": {"host.ip": "{instance}"}}` 過濾。

**查詢一：最近慢查詢明細（前 20 筆，依時間倒序）**

```bash
${CLAUDE_SKILL_DIR}/../scripts/elk-slowlog.sh {elk_sitegroup} '{
  "size": 20,
  "sort": [{"@timestamp": "desc"}],
  "_source": [
    "@timestamp",
    "host.ip",
    "host.name",
    "mysql_source_host",
    "execute_time",
    "sp_name",
    "args",
    "message"
  ],
  "query": {
    "bool": {
      "filter": [
        {"range": {"@timestamp": {"gte": "now-{range}", "lte": "now"}}},
        {"term": {"mysql_log_type": "mysql_slow"}}
      ]
    }
  }
}'
```

> 若有指定 instance，在 filter 陣列加：`{"term": {"host.ip": "{instance}"}}`

**查詢二：Top 10 最慢 SQL（依 execute_time 倒序）**

```bash
${CLAUDE_SKILL_DIR}/../scripts/elk-slowlog.sh {elk_sitegroup} '{
  "size": 10,
  "sort": [{"execute_time": {"order": "desc"}}],
  "_source": [
    "@timestamp",
    "host.ip",
    "mysql_source_host",
    "execute_time",
    "sp_name",
    "args",
    "message"
  ],
  "query": {
    "bool": {
      "filter": [
        {"range": {"@timestamp": {"gte": "now-{range}", "lte": "now"}}},
        {"term": {"mysql_log_type": "mysql_slow"}}
      ]
    }
  }
}'
```

> 若有指定 instance，在 filter 陣列加：`{"term": {"host.ip": "{instance}"}}`

**查詢三：各主機慢查詢總數（aggregation by mysql_source_host）**

```bash
${CLAUDE_SKILL_DIR}/../scripts/elk-slowlog.sh {elk_sitegroup} '{
  "size": 0,
  "query": {
    "bool": {
      "filter": [
        {"range": {"@timestamp": {"gte": "now-{range}", "lte": "now"}}},
        {"term": {"mysql_log_type": "mysql_slow"}}
      ]
    }
  },
  "aggs": {
    "by_host": {
      "terms": {
        "field": "mysql_source_host",
        "size": 20
      }
    }
  }
}'
```

> 腳本輸出 `.aggregations` JSON，讀取 `by_host.buckets` 得到各主機慢查詢數量。
> stderr 的 `total: N` 為全部慢查詢總數。

---

### Phase 4：MySQL 實際參數（Qland SHOW VARIABLES）

> 透過 Qland 直接查詢 MySQL 實際執行參數，取代讀取本機 my.cnf，確保分析依據為最新的運行設定。
> 使用 `qland:qland` skill 的執行方式：
> ```bash
> uv run {QLAND_SCRIPT} {qland_env} [--server "{qland_server}"] "<SQL>"
> ```
> 其中 `{QLAND_SCRIPT}` 路徑請依實際 qland plugin 安裝位置填入（執行 `which qland-query.py` 或查 plugin cache 目錄）。

#### Server 選擇邏輯

**未指定 instance** → 不加 `--server`，Qland 使用預設 server；查完後在報告標注連到的 hostname。

**有指定 instance** → 需找出對應的 Qland server 名稱：

1. 先不加 `--server` 查一次 `SELECT @@hostname, @@server_id`，若 hostname 符合 instance → 直接用
2. 若不符合，依序嘗試可用 server 名稱（可透過查詢錯誤訊息取得 server 清單）直到 hostname 匹配
3. 若仍找不到，告知使用者列出已知 server 對應關係，請其確認正確的 `--server` 名稱

#### 查詢指令

```bash
uv run ${AT_REPO_ROOT:-$HOME}/PLACEHOLDER_AT_TOOLS_REPO/plugins/qland/skills/qland/scripts/qland-query.py {qland_env} [--server "{qland_server}"] "SHOW VARIABLES WHERE Variable_name IN (
  'innodb_buffer_pool_size',
  'innodb_buffer_pool_instances',
  'innodb_log_file_size',
  'innodb_log_files_in_group',
  'innodb_flush_log_at_trx_commit',
  'innodb_io_capacity',
  'innodb_io_capacity_max',
  'innodb_read_io_threads',
  'innodb_write_io_threads',
  'innodb_page_cleaners',
  'max_connections',
  'thread_cache_size',
  'slow_query_log',
  'long_query_time',
  'tmp_table_size',
  'max_heap_table_size',
  'sort_buffer_size',
  'join_buffer_size',
  'sync_binlog',
  'read_only',
  'super_read_only',
  'slave_parallel_workers',
  'slave_parallel_type',
  'server_id'
)"
```

> `PLACEHOLDER_AT_TOOLS_REPO` 請替換為 at-tools marketplace 在本機的實際 repo 路徑。

#### Qland 錯誤處理

若執行結果出現以下錯誤，**停止 Phase 4**，告知使用者並提供對應指引，Phase 4 欄位標記「未取得（Qland 未設定）」，其他 Phase 資料仍正常產出報告：

| 錯誤訊息 | 說明 | 處理方式 |
|---------|------|---------|
| `Failed to spawn` | Qland 尚未設定 | 告知使用者：「Phase 4 需要 Qland 帳號，請先執行 `/qland:qland-setup` 完成設定後重新執行 health-check。」 |
| `[CONFIG ERROR]` | config.json 不存在或損毀 | 同上，引導執行 `/qland:qland-setup` |
| `[AUTH FAILED]` | 帳號密碼或 OTP 錯誤 | 逐字呈現完整錯誤訊息，並提示：「請執行 `/qland:qland-setup` 重新設定帳號或 OTP secret。」 |
| `Unknown env` | env 名稱不在 config 清單 | 提示：「請執行 `/qland:qland-setup` 確認 {qland_env} 已加入設定。」 |

重點分析參數：

| 參數 | 說明 |
|------|------|
| `innodb_buffer_pool_size` | InnoDB 緩衝池大小，對照 RAM 總量評估比例 |
| `innodb_buffer_pool_instances` | 緩衝池實例數，建議 ≥ 8 |
| `innodb_log_file_size` | Redo log 單檔大小 |
| `innodb_flush_log_at_trx_commit` | 1=最安全、2=效能優先（Replica 可用 2）|
| `innodb_io_capacity` / `innodb_io_capacity_max` | 對照磁碟類型（NVMe 建議 2000~10000）|
| `innodb_read_io_threads` / `innodb_write_io_threads` | 建議 = CPU 核心數（最多 64）|
| `max_connections` | 對照 Connection Usage% 評估是否過度配置 |
| `slow_query_log` / `long_query_time` | 確認慢查詢記錄是否啟用 |
| `tmp_table_size` / `max_heap_table_size` | 記憶體暫存表上限 |
| `sync_binlog` | 1=最安全、10=效能優先 |
| `read_only` / `super_read_only` | 確認主從角色 |
| `slave_parallel_workers` | 對照 CPU 核心數評估並行度設定 |

---

### Phase 5：交叉分析與報告

整合 Phase 1~4 的資料，由 Claude 根據訓練知識自動分析，產出結構化報告。

**多實例分析重點**：
- 各實例指標是否一致？若某台明顯偏高，優先排查該台
- 是否為主從架構？從庫 Threads Running 偏高但主庫正常，通常是 Replication lag 問題
- SHOW VARIABLES 各台是否一致？若有差異列出並說明影響

**單實例分析重點**：
- 效能瓶頸？是否特別由哪隻 SP 造成？
- 是否為主從架構？確認 `read_only` 狀態
- SHOW VARIABLES 設置是否合理？有無優化空間？

參考 `mysql-metrics`、`node-metrics`、`slow-log`、`mysql-config` 四個 skill 的分析知識。

---

## 輸出格式

```markdown
## MySQL DBA 健康報告 — {env} | {start_time} ~ {end_time} (GMT+8)
（共 {N} 台實例：{ip1}、{ip2}、...）

---

### 一、mysqld_exporter 指標總覽（各實例）

| 實例 | Threads Running（當前/峰值） | Slow Queries | Connection% | Buffer Pool Hit% | Row Lock Waits（區間累積） | QPS | 狀態 |
|------|---------------------------|-------------|-------------|-----------------|---------------|-----|------|

### 二、主機資源指標總覽（各實例）

#### 機器規格
| 實例 | RAM 總量(GB) | CPU 核心數 | 磁碟（device: 類型/容量GB） | 網路速度(Gbps) |
|------|------------|-----------|--------------------------|--------------|

#### 基礎資源
| 實例 | CPU Total% | CPU User% | CPU Sys% | CPU IOWait% | CPU Steal% | CPU SoftIRQ% | Memory% | Disk Read(MB/s) | Disk Write(MB/s) | Disk 使用% | 狀態 |
|------|-----------|----------|---------|------------|-----------|-------------|---------|----------------|-----------------|-----------|------|

#### Disk 效能（當前 / 峰值）
| 實例 | Read IOPS（當前/峰值） | Write IOPS（當前/峰值） | Disk Busy%（當前/峰值） | Queue Depth（當前/峰值） | Read Latency(ms) | Write Latency(ms) | 狀態 |
|------|----------------------|----------------------|----------------------|------------------------|-----------------|-------------------|------|

### 三、Slow Query 分析（ELK，過去 {range}）

#### 各實例慢查詢總數（門檻：1s）
| 實例 | 慢查詢數 |
|------|---------|

#### Top 10 最慢 SQL
| 實例 | SQL（前 120 字） | query_time(s) | rows_examined | db |
|------|-----------------|--------------|---------------|-----|

### 四、MySQL 實際參數（SHOW VARIABLES）

| 參數 | {ip1} | {ip2} | {ip3} | 建議值 | 評估 |
|------|-------|-------|-------|--------|------|

（若各台設定不同，標記 ⚠️ 差異）

---

### 五、交叉分析

| 觀察 | 相關實例 | 可能原因 |
|------|---------|---------|

---

### 六、綜合評估

| 層面 | 狀態 | 主要問題實例 |
|------|------|------------|
| DB 效能 | ✅ / ⚠️ / ❗ | |
| 主機資源 | ✅ / ⚠️ / ❗ | |
| 慢查詢 | ✅ / ⚠️ / ❗ | |
| 參數設定 | ✅ / ⚠️ / ❗ | |

### 七、優化建議

1. **[P0] {標題}**（影響實例：{ip}）：{描述與具體建議值}
2. **[P1] {標題}**：{描述與具體建議值}
3. **[P2] {標題}**：{描述與具體建議值}
```

---

## Communication Language

**IMPORTANT**: All communication with the user must be in **Traditional Chinese (繁體中文)**.
