---
name: slow-log
description: |
  分析 MySQL slow query log（來自 ELK 或 filebeat），找出效能問題 SQL 並提供優化建議。
  Use when: 收到 slow log 資料、討論慢查詢、需要解讀 SQL 執行效能、
  或需要針對特定 SQL 給出索引 / 改寫建議時。
---

# MySQL Slow Query Log 分析知識

提供 slow log 資料的判讀標準、問題識別與優化建議方法。

## Language Policy

- **AI responds**: Default to Traditional Chinese (繁體中文)

## When to Apply

- 收到 ELK slow log 查詢結果時
- 需要解讀 `query_time`、`rows_examined`、`rows_sent` 等欄位時
- 需要針對慢查詢給出優化建議時

---

## Slow Log 關鍵欄位說明

| 欄位 | 說明 | 判讀重點 |
|------|------|---------|
| `query_time` | SQL 執行時間（秒） | 越高越嚴重 |
| `rows_examined` | 掃描的行數 | 越高代表越可能缺少索引 |
| `rows_sent` | 回傳的行數 | `rows_examined >> rows_sent` 表示全表掃描嫌疑 |
| `rows_examined / rows_sent` | 掃描效率比 | > 100 表示索引效率低落 |
| `lock_time` | 等待鎖的時間（秒） | 高 lock_time 代表有鎖爭用 |
| `sql_text` | 實際 SQL 語句 | 用來找優化點 |
| `db` | 資料庫名稱 | 定位問題 schema |
| `user` | 執行的用戶 | 定位來源服務 |

---

## 問題 SQL 識別規則

### 1. 全表掃描（最常見）

**特徵**：`rows_examined` 遠大於 `rows_sent`（比例 > 100）

**常見原因**：
- WHERE 條件欄位無索引
- 使用了函數導致索引失效（如 `WHERE DATE(created_at) = '2026-01-01'`）
- 隱式型別轉換（如 VARCHAR 欄位用整數比較）
- LIKE 以 `%` 開頭（如 `LIKE '%keyword'`）

**建議**：
```sql
-- 用 EXPLAIN 確認執行計畫
EXPLAIN SELECT ...;
-- 確認 type 欄位：ref > range > index > ALL（ALL 表示全表掃描）
-- 確認 Extra 欄位是否含 Using filesort / Using temporary
```

### 2. 缺少索引

**判斷**：EXPLAIN 結果 `type = ALL`、`key = NULL`

**建議**：
```sql
-- 為 WHERE / JOIN ON / ORDER BY 欄位加索引
ALTER TABLE your_table ADD INDEX idx_col (column_name);
-- 複合索引遵循最左匹配原則
ALTER TABLE your_table ADD INDEX idx_multi (col1, col2, col3);
```

### 3. 排序效能問題

**特徵**：EXPLAIN 結果 `Extra` 含 `Using filesort`

**常見原因**：ORDER BY 欄位無索引，或索引欄位順序與排序不符

### 4. 臨時表問題

**特徵**：EXPLAIN 結果 `Extra` 含 `Using temporary`

**常見原因**：GROUP BY 欄位無索引、DISTINCT 操作

---

## 優化建議範本

分析 slow log 後，針對每條問題 SQL 提供：

```markdown
### SQL #N（query_time: Xs，rows_examined: N）

**SQL**：
\`\`\`sql
{原始 SQL，截斷至 200 字元}
\`\`\`

**問題**：{描述問題，如：全表掃描 / 缺少索引 / filesort}

**優化建議**：
1. {具體建議，如：在 column_X 上建立索引}
2. {SQL 改寫建議（如有）}

**預估效果**：{rows_examined 預期從 N 降至 M}
```

---

## 常見 SQL 反模式速查

| 反模式 | 範例 | 修正方向 |
|--------|------|---------|
| SELECT * | `SELECT * FROM orders` | 只取需要的欄位 |
| 函數包住索引欄位 | `WHERE YEAR(created_at) = 2026` | 改為 `WHERE created_at BETWEEN '2026-01-01' AND '2026-12-31'` |
| 隱式轉型 | `WHERE user_id = '12345'`（user_id 為 INT） | 統一型別 |
| LIKE 前綴萬用字元 | `WHERE name LIKE '%Jay'` | 考慮全文搜索或反轉字串 |
| OR 條件 | `WHERE a = 1 OR b = 2` | 改為 UNION ALL（若各自有索引） |
| NOT IN 大量資料 | `WHERE id NOT IN (SELECT ...)` | 改為 LEFT JOIN + IS NULL |
| 在迴圈中查詢 | N+1 查詢 | 改為一次 JOIN 或 IN 查詢 |
