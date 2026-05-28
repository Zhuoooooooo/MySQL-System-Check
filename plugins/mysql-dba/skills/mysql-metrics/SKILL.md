---
name: mysql-metrics
description: |
  分析 mysqld_exporter Prometheus 指標，判斷 MySQL 效能狀態。
  Use when: 收到 mysqld_exporter 指標數據、討論 MySQL 連線數 / 慢查詢 / InnoDB buffer pool /
  row lock / QPS 等指標、或需要判斷指標是否異常時。
---

# mysqld_exporter 指標分析知識

提供 mysqld_exporter 各指標的判讀標準與分析方法，供 Claude 分析時參考。

## Language Policy

- **AI responds**: Default to Traditional Chinese (繁體中文)

## When to Apply

- 收到 Prometheus mysqld_exporter 原始數據時
- 討論 MySQL DB 層效能問題時
- 判斷某個指標是否需要處理時
- 交叉分析 DB 指標與其他系統指標時

---

## 指標判讀標準

### Threads Running（活動執行緒數）

| 狀態 | 判斷條件 | 意義 |
|------|---------|------|
| ✅ 正常 | 當前值 < 10 | DB 負載輕 |
| ⚠️ 注意 | 10 ≤ 當前值 < 30 | DB 有一定負載，觀察趨勢 |
| ❗ 警告 | 30 ≤ 當前值 < 80 | DB 負載偏高，需排查慢查詢 |
| 🚨 危急 | 當前值 ≥ 80 | DB 可能瀕臨飽和，查詢堆積 |

> **峰值 vs 平均差距 > 10x**：代表有明顯瞬間尖峰，需確認是否有 batch job 或定時任務。

### Slow Queries 累計（回溯期間增量）

以 2h 為基準，依時間等比例調整：

| 狀態 | 2h 累計 | 意義 |
|------|---------|------|
| ✅ 正常 | < 50 | 慢查詢少 |
| ⚠️ 注意 | 50 ~ 200 | 有慢查詢，需看 ELK 了解 pattern |
| ❗ 警告 | 200 ~ 500 | 慢查詢偏多，需優化 |
| 🚨 危急 | > 500 | 大量慢查詢，影響整體效能 |

### Connection Usage（連線使用率）

| 狀態 | 條件 | 意義 |
|------|------|------|
| ✅ 正常 | < 50% | 連線池充裕 |
| ⚠️ 注意 | 50% ~ 70% | 建議觀察高峰期 |
| ❗ 警告 | 70% ~ 85% | 需考慮調高 max_connections 或優化連線釋放 |
| 🚨 危急 | > 85% | 服務可能因連線耗盡報錯 |

### Buffer Pool Hit Rate（InnoDB 命中率）

| 狀態 | 條件 | 意義 |
|------|------|------|
| ✅ 正常 | ≥ 99% | Buffer pool 充足，多數讀取來自記憶體 |
| ⚠️ 注意 | 97% ~ 99% | 略有磁碟讀取，觀察是否惡化 |
| ❗ 警告 | 95% ~ 97% | Buffer pool 可能不足，考慮調大 innodb_buffer_pool_size |
| 🚨 危急 | < 95% | 大量磁碟 I/O，嚴重影響查詢效能 |

### Row Lock Waits（行鎖等待）

以 2h 為基準：

| 狀態 | 2h 累計 | 意義 |
|------|---------|------|
| ✅ 正常 | < 1,000 | 鎖衝突少 |
| ⚠️ 注意 | 1,000 ~ 10,000 | 有一定鎖爭用，觀察是否有 deadlock |
| ❗ 警告 | 10,000 ~ 50,000 | 鎖爭用頻繁，需查 ELK 找 deadlock log |
| 🚨 危急 | > 50,000 | 嚴重鎖爭用，需立即排查熱點 SQL |

### Row Lock Time Avg（平均行鎖等待時間）

| 狀態 | 條件 | 意義 |
|------|------|------|
| ✅ 正常 | < 100ms | 鎖等待時間短 |
| ⚠️ 注意 | 100ms ~ 1s | 有鎖延遲，影響部分請求 |
| ❗ 警告 | 1s ~ 5s | 鎖等待嚴重，用戶可感知延遲 |
| 🚨 危急 | > 5s | 可能有 deadlock 或長事務 |

---

## 交叉分析規則

| 觀察組合 | 可能原因 | 建議行動 |
|---------|---------|---------|
| Threads Running 高 + Slow Queries 多 | 慢查詢導致執行緒堆積 | 查 ELK slow log 找 Top SQL |
| Threads Running 高 + Row Lock Waits 多 | 鎖爭用導致查詢等待 | 查 deadlock log，找熱點寫入操作 |
| Buffer Pool Hit Rate 低 + Disk I/O 高 | innodb_buffer_pool_size 不足 | 調大 buffer pool（建議 70~80% 實體 RAM） |
| Connection Usage 高 + Threads Running 低 | 連線洩漏，大量 idle 連線 | 檢查應用層連線池設定 |
| QPS 高 + Threads Running 正常 | 查詢效率好，系統健康 | 無需處理 |
| QPS 低 + Threads Running 高 | 查詢效率極差，少量查詢卡住大量執行緒 | 立即排查 slow log |
