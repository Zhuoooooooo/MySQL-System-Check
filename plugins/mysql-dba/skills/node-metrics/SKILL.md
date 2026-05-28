---
name: node-metrics
description: |
  分析 node_exporter Prometheus 指標，判斷 MySQL 主機資源狀態。
  Use when: 收到 node_exporter 指標（CPU / Memory / Disk I/O）、
  討論 MySQL 主機資源是否成為效能瓶頸、或主機層與 DB 層指標需要交叉分析時。
---

# node_exporter 主機指標分析知識

提供 node_exporter 各指標的判讀標準，重點聚焦在與 MySQL 效能相關的資源層分析。

## Language Policy

- **AI responds**: Default to Traditional Chinese (繁體中文)

## When to Apply

- 收到 node_exporter 主機指標數據時
- 判斷主機資源是否成為 MySQL 瓶頸時
- DB 效能異常時需要排查是否為主機層問題時

---

## 指標判讀標準

### CPU 使用率

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 60% | CPU 充裕 |
| ⚠️ 注意 | 60% ~ 80% | 高負載期間可能影響查詢延遲 |
| ❗ 警告 | 80% ~ 90% | 查詢解析與排序效能下降 |
| 🚨 危急 | > 90% | CPU 瓶頸，全面影響 MySQL 效能 |

> **MySQL 高 CPU 常見原因**：大量 filesort（缺少索引）、複雜 JOIN、全表掃描、`COUNT(*)` 無索引。

### Memory 使用率

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 70% | 記憶體充足，buffer pool 運作正常 |
| ⚠️ 注意 | 70% ~ 80% | 需確認 buffer pool 設定是否合理 |
| ❗ 警告 | 80% ~ 90% | 可能有 OOM 風險，MySQL 可能被 OOMKill |
| 🚨 危急 | > 90% | 立即排查記憶體用量，調整 buffer pool |

> **innodb_buffer_pool_size 建議**：設為實體 RAM 的 70~80%（預留 OS 與其他服務用量）。
> 記憶體使用率高時，先確認 buffer pool 是否設定過大。

### Disk Read（MB/s）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 50 MB/s | Buffer pool 命中率高，少量磁碟讀取 |
| ⚠️ 注意 | 50 ~ 150 MB/s | Buffer pool 可能不足，觀察 hit rate |
| ❗ 警告 | 150 ~ 300 MB/s | 大量磁碟讀取，查詢效能受影響 |
| 🚨 危急 | > 300 MB/s | 磁碟 I/O 飽和，DB 幾乎全靠磁碟 |

> 高 Disk Read 通常對應低 Buffer Pool Hit Rate，兩者需同時觀察。

### Disk Write（MB/s）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 30 MB/s | 正常寫入 |
| ⚠️ 注意 | 30 ~ 100 MB/s | 寫入偏多，確認 redo log 設定 |
| ❗ 警告 | 100 ~ 200 MB/s | 高寫入壓力，可能有 checkpoint 風暴 |
| 🚨 危急 | > 200 MB/s | 磁碟寫入飽和，影響事務 commit 延遲 |

> 高 Disk Write + Row Lock Waits 高 → 通常是熱點 UPDATE/INSERT 導致的寫入放大。

### Disk 使用率（MySQL 資料目錄）

| 狀態 | 條件 | 影響 |
|------|------|------|
| ✅ 正常 | < 70% | 空間充足 |
| ⚠️ 注意 | 70% ~ 80% | 規劃擴容 |
| ❗ 警告 | 80% ~ 90% | 需立即清理或擴容 |
| 🚨 危急 | > 90% | MySQL 可能因磁碟空間不足停止寫入 |

---

## 主機資源 vs DB 效能交叉分析

| 主機指標 | DB 指標 | 可能瓶頸 | 建議 |
|---------|---------|---------|------|
| CPU 高 | Threads Running 高 | 慢查詢消耗 CPU | 優化 SQL，加索引 |
| Memory 高 | Buffer Pool Hit Rate 低 | Buffer pool 設太大 OOM 或太小不夠用 | 調整 innodb_buffer_pool_size |
| Disk Read 高 | Buffer Pool Hit Rate 低 | Buffer pool 不足 | 調大 buffer pool |
| Disk Write 高 | Row Lock Waits 高 | 熱點寫入 + 鎖爭用 | 查熱點 SQL，考慮分表或批次寫入 |
| CPU 正常、Disk 正常 | Threads Running 高 | 鎖等待，執行緒卡住但不消耗資源 | 查 deadlock，找長事務 |
