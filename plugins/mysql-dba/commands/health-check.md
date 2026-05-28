# MySQL DBA Health Check

> **Command**: `/mysql-dba:health-check`
> **Purpose**: 整合 mysqld_exporter、node_exporter、ELK slow log、my.cnf，產出 MySQL 效能診斷報告與優化建議
> **Scope**: 一個環境下的所有 MySQL 實例（可選定單台深入分析，預設時間區間 2h）

---

## 環境對照表

> ⚙️ **填入說明**：將下表各 `PLACEHOLDER_*` 替換為你的實際環境資訊。
> - `sitegroup` 欄位需與 `scripts/elk-slowlog.sh` 的 case 識別碼一致
> - `mysql_data_mount` 為 MySQL 資料磁碟實際 mount point（用於磁碟使用率查詢）
> - `cnf_dir` 為本機存放各台 my.cnf 的目錄，建議以 IP 命名（例：`10.0.0.1.cnf`）

| 環境代碼 | Prometheus URL | ELK sitegroup | MySQL 資料 mount | my.cnf 本機目錄 |
|----------|---------------|---------------|-----------------|----------------|
| `env1-uat` | `PLACEHOLDER_ENV1_UAT_PROMETHEUS_URL` | `env1-uat` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_CNF_DIR/env1-uat/` |
| `env1-prd` | `PLACEHOLDER_ENV1_PRD_PROMETHEUS_URL` | `env1-prd` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_CNF_DIR/env1-prd/` |
| `env2-uat` | `PLACEHOLDER_ENV2_UAT_PROMETHEUS_URL` | `env2-uat` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_CNF_DIR/env2-uat/` |
| `env2-prd` | `PLACEHOLDER_ENV2_PRD_PROMETHEUS_URL` | `env2-prd` | `PLACEHOLDER_MYSQL_DATA_MOUNT` | `PLACEHOLDER_CNF_DIR/env2-prd/` |

---

## 確認查詢參數

從使用者訊息中取得以下參數，缺少必填的要詢問：

| 參數 | 必填 | 說明 | 預設值 | 範例 |
|------|------|------|--------|------|
| env | 是 | 環境代碼 | — | `env1-uat`、`env1-prd`、`env2-uat`、`env2-prd` |
| instance | 否 | 指定單台 DB IP（不填則查整個環境所有實例） | 全部 | `10.0.0.1` |
| range | 否 | 回溯時間區間 | `2h` | `1h`、`6h`、`1d` |

根據 `env` 從環境對照表解析 `{prometheus_url}`、`{elk_sitegroup}`、`{mysql_data_mount}`、`{mycnf_dir}`。

**instance 參數處理邏輯**：
- 未指定 → Prometheus PromQL **不加 instance 過濾**，結果會依實例分列顯示
- 有指定（如 `10.0.0.1`）→ PromQL 加 `{instance=~"10.0.0.1(:.*)?"}` 過濾（兼容有 port 與無 port 兩種 label 格式）；my.cnf 讀 `{mycnf_dir}/{instance}.cnf`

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

| # | 指標名稱 | PromQL | 說明 |
|---|---------|--------|------|
| 1 | CPU 使用率（%） | `100 - avg by (instance) (rate(node_cpu_seconds_total{INSTANCE_FILTER,mode="idle"}[5m])) * 100` | 各實例 CPU 使用率 |
| 2 | Memory 使用率（%） | `(1 - node_memory_MemAvailable_bytes{INSTANCE_FILTER} / node_memory_MemTotal_bytes{INSTANCE_FILTER}) * 100` | 各實例記憶體使用率 |
| 3 | Disk Read（MB/s） | `rate(node_disk_read_bytes_total{INSTANCE_FILTER}[5m]) / 1024 / 1024` | 各實例磁碟讀取速率 |
| 4 | Disk Write（MB/s） | `rate(node_disk_written_bytes_total{INSTANCE_FILTER}[5m]) / 1024 / 1024` | 各實例磁碟寫入速率 |
| 5 | Disk 使用率（%） | `(1 - node_filesystem_avail_bytes{INSTANCE_FILTER,mountpoint=~"{mysql_data_mount}"} / node_filesystem_size_bytes{INSTANCE_FILTER,mountpoint=~"{mysql_data_mount}"}) * 100` | 各實例 MySQL 資料目錄使用率 |

> **Disk 使用率說明**：若查詢無資料，請先查詢 `node_filesystem_avail_bytes{instance=~"IP"}` 確認實際 mountpoint，
> 再填入正確的 `{mysql_data_mount}`（MySQL 資料目錄的實際 mount point，不一定是 datadir 本身）。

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

### Phase 4：my.cnf 讀取

**有指定 instance**（讀取該台的 my.cnf）：

```bash
cat {mycnf_dir}/{instance}.cnf
```

**未指定 instance**（列出所有可用的 cnf 檔，讓使用者選擇）：

```bash
ls {mycnf_dir}/*.cnf
```

然後詢問使用者：「找到以下 my.cnf 檔案，請問要讀取哪一台？或全部逐一比對？」
若使用者選全部，依序讀取並比較各台差異。

重點擷取以下參數：

| 參數 | 說明 |
|------|------|
| `innodb_buffer_pool_size` | InnoDB 緩衝池大小 |
| `innodb_buffer_pool_instances` | 緩衝池實例數 |
| `innodb_log_file_size` | Redo log 大小 |
| `innodb_flush_log_at_trx_commit` | 資料安全 vs 效能設定 |
| `max_connections` | 最大連線數 |
| `thread_cache_size` | 執行緒快取大小 |
| `slow_query_log` | 是否啟用 slow log |
| `long_query_time` | 慢查詢門檻（秒） |
| `query_cache_type` | Query cache 設定（MySQL 5.7 適用，8.0 已移除）|
| `tmp_table_size` / `max_heap_table_size` | 記憶體暫存表大小 |

---

### Phase 5：交叉分析與報告

整合 Phase 1~4 的資料，由 Claude 根據訓練知識自動分析，產出結構化報告。

**多實例分析重點**：
- 各實例指標是否一致？若某台明顯偏高，優先排查該台
- 是否為主從架構？從庫 Threads Running 偏高但主庫正常，通常是 Replication lag 問題
- my.cnf 各台是否一致？若有差異列出並說明影響

**單實例分析重點**：
- 效能瓶頸？是否特別由哪隻 SP 造成？
- 是否為主從架構？確認 `read_only` 狀態
- my.cnf 設置是否合理？有無優化空間？

參考 `mysql-metrics`、`node-metrics`、`slow-log`、`mysql-config` 四個 skill 的分析知識。

---

## 輸出格式

```markdown
## MySQL DBA 健康報告 — {env} @ {date} ({range})
（共 {N} 台實例：{ip1}、{ip2}、...）

---

### 一、mysqld_exporter 指標總覽（各實例）

| 實例 | Threads Running（當前/峰值） | Slow Queries | Connection% | Buffer Pool Hit% | Row Lock Waits | QPS | 狀態 |
|------|---------------------------|-------------|-------------|-----------------|---------------|-----|------|

### 二、主機資源指標總覽（各實例）

| 實例 | CPU% | Memory% | Disk Read(MB/s) | Disk Write(MB/s) | Disk 使用% | 狀態 |
|------|------|---------|----------------|-----------------|-----------|------|

### 三、Slow Query 分析（ELK，過去 {range}）

#### 各實例慢查詢總數（門檻：1s）
| 實例 | 慢查詢數 |
|------|---------|

#### Top 10 最慢 SQL
| 實例 | SQL（前 120 字） | query_time(s) | rows_examined | db |
|------|-----------------|--------------|---------------|-----|

### 四、my.cnf 關鍵參數

| 參數 | {ip1} | {ip2} | {ip3} | 建議值 |
|------|-------|-------|-------|--------|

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
