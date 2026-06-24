# mysql-dba Plugin

MySQL DBA 效能分析工具集，整合 Prometheus 指標、ELK slow log、Qland SHOW VARIABLES，產出完整診斷報告與優化建議。

---

## 快速開始

### 1. 安裝

```
/plugin marketplace add /path/to/mysql-dba-market
/plugin install mysql-dba@mysql-dba
```

### 2. 設定 Qland（第一次使用必做）

Phase 4 需要透過 Qland 查詢 MySQL 實際參數，請先完成設定：

```
/qland:qland-setup
```

> 若尚未安裝 at-tools marketplace，請先安裝：
> ```
> /plugin marketplace add /path/to/at-tools
> /plugin install qland@aaz
> /qland:qland-setup
> ```

### 3. 執行健康檢查

```
/mysql-dba:health-check ot-prd
/mysql-dba:health-check nv-prd 10.34.113.21
/mysql-dba:health-check ot-prd 10.12.114.21 6h
```

---

## 指令說明

### `/mysql-dba:health-check`

執行完整 MySQL 健康檢查，產出五大面向診斷報告。

**語法**：

```
/mysql-dba:health-check <env> [instance] [range]
```

**參數**：

| 參數 | 必填 | 說明 | 預設值 |
|------|------|------|--------|
| `env` | 是 | 環境代碼（見環境對照表，需填入 `commands/health-check.md`）| — |
| `instance` | 否 | 指定單台 DB IP，不填則查整個環境全部實例 | 全部 |
| `range` | 否 | 回溯時間區間 | `2h` |

**範例**：

```
# 查 OT Prod 所有 DB，預設 2h
/mysql-dba:health-check ot-prd

# 查 NV Prod 單台 DB，指定 IP
/mysql-dba:health-check nv-prd 10.34.113.21

# 查 OT Prod 單台 DB，回溯 6 小時
/mysql-dba:health-check ot-prd 10.12.114.21 6h
```

---

## 報告內容

每次健康檢查產出七個區塊：

| 區塊 | 來源 | 說明 |
|------|------|------|
| 一、mysqld_exporter 指標 | Prometheus | Threads Running、QPS、Connection%、Buffer Pool Hit%、Row Lock |
| 二、主機資源指標 | Prometheus | CPU、Memory、Disk IOPS/Busy/Latency、機器規格 |
| 三、Slow Query 分析 | ELK | 慢查詢總數、Top 10 最慢 SQL、Rows_examined |
| 四、MySQL 實際參數 | Qland SHOW VARIABLES | InnoDB、連線、Replication 等 24 個關鍵參數 |
| 五、交叉分析 | Claude 推論 | 多面向資料關聯分析 |
| 六、綜合評估 | Claude 推論 | 四個層面狀態評等（✅ / ⚠️ / ❗）|
| 七、優化建議 | Claude 推論 | P0/P1/P2 分級建議，含具體參數值 |

---

## 前置需求

| 項目 | 說明 |
|------|------|
| Prometheus | 已部署 mysqld_exporter 和 node_exporter，且本機可連線 |
| ELK | MySQL slow log 已透過 filebeat 送入 Elasticsearch（自定義 pipeline 欄位格式）|
| Qland | 已安裝 at-tools marketplace 並完成 `/qland:qland-setup` |
| jq | `scripts/elk-slowlog.sh` 依賴 jq 解析 JSON（`apt install jq` 或 `brew install jq`） |

---

## 設定步驟

### 1. 填入環境資訊（`commands/health-check.md`）

開啟 `commands/health-check.md`，填入環境對照表中各環境的：
- Prometheus URL
- ELK sitegroup
- MySQL 資料磁碟 mount point
- Qland env 名稱（對應 `/qland:qland-setup` 設定的 env）

### 2. 填入 ELK 連線資訊（`scripts/elk-slowlog.sh`）

開啟 `scripts/elk-slowlog.sh`，為每個環境填入：
- `ES_HOST`：Elasticsearch 主機 URL
- `ES_API_KEY`：認證 API Key
- `SLOWLOG_INDEX`：Slow log 的 index 或 data stream 名稱

### 3. 填入 Qland script 路徑（`commands/health-check.md` Phase 4）

將 `PLACEHOLDER_AT_TOOLS_REPO` 替換為 at-tools marketplace 在本機的實際 repo 路徑。

### 4. 設定 Qland 帳號

```
/qland:qland-setup
```

---

## ELK Slow Log 欄位說明

本工具使用自定義 filebeat pipeline 欄位格式：

```json
{
  "mysql_log_type": "mysql_slow",
  "execute_time": "3.5",
  "host.ip": ["10.0.0.1"],
  "mysql_source_host": "db-server-name",
  "sp_name": "StoredProcName",
  "args": "(...)",
  "message": "# Query_time: 3.5 Lock_time: 0.0 Rows_sent: 1 Rows_examined: 10000\n..."
}
```

若你的環境使用 filebeat 官方 MySQL module（欄位為 `mysql.slowlog.*`），需修改 `scripts/elk-slowlog.sh` 的查詢欄位。

---

## Skills（自動觸發）

對話中提到相關主題時，以下 skill 會自動載入輔助分析：

| Skill | 觸發條件 |
|-------|---------|
| `mysql-metrics` | 討論 mysqld_exporter 指標、InnoDB、連線數 |
| `node-metrics` | 討論主機 CPU / Memory / Disk 指標 |
| `slow-log` | 討論 slow query、慢查詢分析 |
| `mysql-config` | 討論 MySQL 參數、配置優化 |
