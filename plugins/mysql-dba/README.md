# mysql-dba Plugin

MySQL DBA 效能分析工具集，整合四個資料來源進行交叉分析，提供效能診斷與參數優化建議。

## 資料來源

| 來源 | 工具 | 取得方式 |
|------|------|---------|
| mysqld_exporter 指標 | Prometheus | WebFetch HTTP API |
| node_exporter 指標 | Prometheus | WebFetch HTTP API |
| MySQL Slow Log | ELK / Elasticsearch | `scripts/elk-slowlog.sh` |
| MySQL 配置 | my.cnf | Read tool |

## Commands

### `/mysql-dba:health-check`

執行完整 MySQL 健康檢查，產出效能報告與優化建議。

**使用方式**：

```
/mysql-dba:health-check
/mysql-dba:health-check env=ot-prd range=6h
/mysql-dba:health-check env=ot-prd instance=10.0.0.1 range=1h
```

**參數**：

| 參數 | 說明 | 預設值 |
|------|------|--------|
| `env` | 環境代碼（對應 health-check.md 環境對照表） | 必填 |
| `instance` | DB server IP | 不填則查詢整個環境所有實例 |
| `range` | 回溯時間區間 | `2h` |

## Skills（自動觸發）

| Skill | 觸發條件 |
|-------|---------|
| `mysql-metrics` | 討論 mysqld_exporter 指標、InnoDB、連線數 |
| `node-metrics` | 討論主機 CPU / Memory / Disk 指標 |
| `slow-log` | 討論 slow query、慢查詢分析 |
| `mysql-config` | 討論 my.cnf 參數、配置優化 |

## 安裝前置需求

1. **Prometheus** — 已部署 mysqld_exporter 和 node_exporter
2. **ELK** — MySQL slow log 已透過 filebeat 或自定義 pipeline 送入 Elasticsearch
3. **my.cnf** — 執行 Claude Code 的主機可讀取各台 DB 的 my.cnf（建議以 IP 為檔名存放）
4. **jq** — `scripts/elk-slowlog.sh` 依賴 jq 解析 JSON（`apt install jq` 或 `brew install jq`）

## 設定步驟

### 1. 填入環境資訊（`commands/health-check.md`）

開啟 `commands/health-check.md`，找到環境對照表，填入各環境的：
- Prometheus URL
- ELK sitegroup（用於 elk-slowlog.sh 的 case 識別）
- MySQL 資料磁碟 mount point（用於磁碟使用率查詢）
- my.cnf 本機存放目錄

### 2. 填入 ELK 連線資訊（`scripts/elk-slowlog.sh`）

開啟 `scripts/elk-slowlog.sh`，為每個環境填入：
- `ES_HOST`：Elasticsearch 主機 URL
- `ES_API_KEY`：認證 API Key
- `SLOWLOG_INDEX`：Slow log 的 index 或 data stream 名稱

> **注意**：此腳本預設使用 filebeat MySQL module 的欄位格式（`mysql.slowlog.*`）。
> 若你的 ELK 使用自定義 pipeline，需對應修改查詢欄位名稱。
> 請先用 `GET /your-index/_search?size=1` 確認實際欄位結構。

### 3. 準備 my.cnf 檔案

將各台 DB server 的 my.cnf 複製到本機，以 IP 命名：

```
/path/to/your/cnf-dir/
├── 10.0.0.1.cnf
├── 10.0.0.2.cnf
└── 10.0.0.3.cnf
```

### 4. 安裝 Plugin

```
/plugin marketplace add /path/to/mysql-dba-market
/plugin install mysql-dba@mysql-dba
```

## ELK Slow Log 欄位說明

本工具支援兩種 ELK 格式，使用前請確認你的環境使用哪種：

### 方案 A：filebeat 官方 MySQL module（預設）
```json
{ "event.dataset": "mysql.slowlog",
  "mysql.slowlog.query_time.sec": 3.5,
  "mysql.slowlog.rows_examined": 10000,
  "mysql.slowlog.query": "SELECT ...",
  "host.ip": "10.0.0.1" }
```

### 方案 B：自定義 pipeline（需修改 elk-slowlog.sh）
```json
{ "mysql_log_type": "mysql_slow",
  "execute_time": "3.5",
  "host.ip": ["10.0.0.1"],
  "mysql_source_host": "db-server-name",
  "sp_name": "StoredProcName",
  "message": "# Query_time: 3.5 ..." }
```
