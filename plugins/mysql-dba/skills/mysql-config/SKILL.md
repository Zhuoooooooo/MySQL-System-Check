---
name: mysql-config
description: |
  分析 my.cnf 設定，判斷參數是否合理並提供優化建議。
  Use when: 收到 my.cnf 內容、討論 MySQL 參數調整、
  需要針對特定硬體規格給出 innodb_buffer_pool_size / max_connections 等建議值時。
---

# my.cnf 參數分析與優化知識

提供 MySQL 重要配置參數的判讀標準與調整建議。

## Language Policy

- **AI responds**: Default to Traditional Chinese (繁體中文)

## When to Apply

- 收到 my.cnf 原始內容時
- 需要根據硬體規格（RAM、CPU、磁碟型別）給出建議值時
- 需要解釋某個參數的作用與影響時

---

## 關鍵參數判讀表

### InnoDB 核心參數

| 參數 | 建議值 | 說明 |
|------|--------|------|
| `innodb_buffer_pool_size` | 實體 RAM × 70~80% | 最重要的效能參數。若 DB 專用主機可設到 80%，共用主機設 50~60% |
| `innodb_buffer_pool_instances` | CPU 核心數（最多 16） | 減少 buffer pool 鎖爭用，RAM > 8GB 時建議設 8 |
| `innodb_log_file_size` | 1GB ~ 4GB | Redo log 大小。設太小頻繁 checkpoint 影響寫入；設太大崩潰恢復時間長 |
| `innodb_log_buffer_size` | 64MB ~ 256MB | 事務 commit 前的 log 緩衝，大事務建議加大 |
| `innodb_flush_log_at_trx_commit` | `1`（安全）或 `2`（效能） | `1`：每次 commit flush，最安全；`2`：每秒 flush，效能好但崩潰可能丟 1 秒資料 |
| `innodb_flush_method` | `O_DIRECT` | 避免 double buffering（OS cache + InnoDB buffer），SSD 必設 |
| `innodb_file_per_table` | `ON` | 每張表獨立 .ibd 檔案，便於空間回收 |

### 連線與執行緒

| 參數 | 建議值 | 說明 |
|------|--------|------|
| `max_connections` | 依應用層連線池總數 × 1.2 | 設太大浪費記憶體，設太小應用層報「Too many connections」 |
| `thread_cache_size` | 100 ~ 500 | 快取 thread 避免頻繁建立，`Threads_created` 成長快時需加大 |
| `wait_timeout` | 300 ~ 600（秒） | idle 連線的超時時間。設太大導致連線洩漏 |
| `interactive_timeout` | 同 wait_timeout | 互動連線的超時時間 |

### Slow Query Log

| 參數 | 建議值 | 說明 |
|------|--------|------|
| `slow_query_log` | `ON` | 必須開啟，這是診斷慢查詢的基礎 |
| `slow_query_log_file` | 指定路徑 | 建議放在獨立目錄，與 data 分開 |
| `long_query_time` | `1`（一般）或 `0.5`（嚴格）| 慢查詢門檻。Production 建議 1 秒，調查期間可暫設 0.1 |
| `log_queries_not_using_indexes` | `ON`（調查期）| 記錄未使用索引的查詢，調查後關閉（避免 log 過多）|
| `min_examined_row_limit` | `1000` | 只記錄掃描超過 N 行的慢查詢，減少 log 雜訊 |

### 暫存表與排序

| 參數 | 建議值 | 說明 |
|------|--------|------|
| `tmp_table_size` | 64MB ~ 256MB | 記憶體內暫存表大小上限 |
| `max_heap_table_size` | 同 tmp_table_size | 需與 tmp_table_size 一致 |
| `sort_buffer_size` | 1MB ~ 4MB（per connection） | 排序緩衝，設太大 × 連線數 = 記憶體爆炸 |
| `join_buffer_size` | 1MB ~ 4MB（per connection）| 無索引 JOIN 的緩衝，設太大同上 |
| `read_buffer_size` | 1MB ~ 2MB | Sequential scan 緩衝 |

### Query Cache（MySQL 5.7，8.0 已移除）

| 參數 | 建議值 | 說明 |
|------|--------|------|
| `query_cache_type` | `0`（關閉）| 高併發下 Query Cache 反成瓶頸（全域互斥鎖），建議關閉 |
| `query_cache_size` | `0` | 設為 0 完全停用 |

---

## 常見配置問題

| 問題現象 | 可能的配置原因 | 建議 |
|---------|--------------|------|
| Buffer Pool Hit Rate 低 | `innodb_buffer_pool_size` 太小 | 調大至 RAM × 70% |
| 大量 `Disk_writes` | `innodb_log_file_size` 太小導致頻繁 checkpoint | 調大至 1GB 以上 |
| Too many connections | `max_connections` 設定低於應用層連線數 | 調高，或收緊應用層連線池 |
| 記憶體 OOM | `sort_buffer_size` / `join_buffer_size` 設太大 × 連線數 | 降低 per-connection buffer |
| slow log 沒有記錄 | `slow_query_log = OFF` 或路徑權限問題 | 開啟並確認路徑可寫 |
| MySQL 8.0 Query Cache 警告 | 8.0 已移除 query_cache_* 參數 | 從 my.cnf 移除相關設定 |

---

## 根據主機規格的建議值範本

分析 my.cnf 時，若已知主機規格，套用以下範本：

**16 GB RAM，8 Core，SSD**
```ini
innodb_buffer_pool_size = 12G
innodb_buffer_pool_instances = 8
innodb_log_file_size = 2G
innodb_flush_method = O_DIRECT
max_connections = 500
thread_cache_size = 200
tmp_table_size = 128M
max_heap_table_size = 128M
```

**32 GB RAM，16 Core，SSD**
```ini
innodb_buffer_pool_size = 24G
innodb_buffer_pool_instances = 16
innodb_log_file_size = 4G
innodb_flush_method = O_DIRECT
max_connections = 1000
thread_cache_size = 300
tmp_table_size = 256M
max_heap_table_size = 256M
```
