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

### CPU 指標總覽

> **`node_cpu_seconds_total`** 依 `mode` label 細分，各 mode 加總 ≈ 100%（含 idle）。
> 優先看 **IOWait** 和 **Steal**，這兩者是 VM 上 MySQL 效能異常最常見的隱性原因。

---

#### CPU Total（整體使用率 = 100 - idle）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 60% | CPU 充裕 |
| ⚠️ 注意 | 60% ~ 80% | 高負載期間可能影響查詢延遲 |
| ❗ 警告 | 80% ~ 90% | 查詢解析與排序效能下降 |
| 🚨 危急 | > 90% | CPU 瓶頸，全面影響 MySQL 效能 |

---

#### CPU User（使用者空間）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 50% | MySQL query 執行正常 |
| ⚠️ 注意 | 50% ~ 70% | 確認是否有複雜查詢或大量並發 |
| ❗ 警告 | > 70% | 大量 CPU 消耗在 SQL 執行層 |

> **高 User CPU 常見原因**：全表掃描、無索引 filesort、複雜 JOIN、大量 `COUNT(*)`。

---

#### CPU System（核心空間）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 10% | 核心開銷正常 |
| ⚠️ 注意 | 10% ~ 20% | syscall 或 file I/O 壓力偏高 |
| ❗ 警告 | > 20% | 核心層瓶頸，可能是 I/O 或記憶體管理異常 |

> **高 System CPU 常見原因**：大量小型磁碟 I/O、context switch 頻繁、網路封包處理。

---

#### CPU IOWait（等待磁碟 I/O）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 5% | 磁碟 I/O 不是瓶頸 |
| ⚠️ 注意 | 5% ~ 15% | Buffer Pool 可能不足，部分查詢需讀磁碟 |
| ❗ 警告 | 15% ~ 30% | 磁碟 I/O 成為主要瓶頸，查詢延遲明顯 |
| 🚨 危急 | > 30% | MySQL 幾乎卡在等磁碟，需立即處理 |

> **IOWait 高的交叉確認**：同時看 **Buffer Pool Hit Rate**（應 < 99%）和 **Disk Read MB/s**（偏高）。
> 根本原因通常是 `innodb_buffer_pool_size` 設太小，或有大量全表掃描。

---

#### CPU Steal（Hypervisor 搶佔，VM 特有）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 2% | VM 資源分配正常 |
| ⚠️ 注意 | 2% ~ 5% | 宿主機資源偶有競爭，查詢延遲可能抖動 |
| ❗ 警告 | 5% ~ 10% | 宿主機嚴重競爭，MySQL latency 受影響 |
| 🚨 危急 | > 10% | 需遷移 VM 或擴容宿主機資源 |

> **Steal 高** 但 MySQL 指標正常時，代表問題在基礎架構層而非 DB 本身。
> 實體機（Bare Metal）Steal 通常固定為 0，若非 0 代表監控異常。

---

#### CPU SoftIRQ（軟中斷）

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | < 3% | 網路/中斷處理正常 |
| ⚠️ 注意 | 3% ~ 8% | 網路流量高或 NIC 有壓力 |
| ❗ 警告 | > 8% | 網路層瓶頸，可能影響 MySQL Client 連線 |

> **高 SoftIRQ 常見原因**：大量短連線建立/關閉、NIC 接收封包佇列滿、網路 MTU 問題。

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

## 機器規格指標

### RAM 總量

用於判斷 `innodb_buffer_pool_size` 設定是否合理：

| 條件 | 建議 buffer pool 大小 |
|------|----------------------|
| 一般情況 | RAM × 70~80% |
| 高連線數（> 2,000）| RAM × 60~70%（預留更多給連線 thread）|

> 若 Buffer Pool Hit Rate = 100% 且 Memory 使用率 > 85%，可考慮縮小 buffer pool 釋放空間。

### CPU 核心數

| 參數 | 建議值 |
|------|--------|
| `innodb_read_io_threads` | 核心數（最多 64）|
| `innodb_write_io_threads` | 核心數（最多 64）|
| `innodb_page_cleaners` | = `innodb_buffer_pool_instances` |

### 磁碟類型（node_disk_rotational）

| 值 | 類型 | innodb_io_capacity 建議 | Queue Depth 判斷基準 |
|----|------|------------------------|---------------------|
| 0 | SSD / NVMe | 2,000 ~ 10,000 | > 32 才算飽和 |
| 1 | HDD | 200 ~ 800 | > 1 就需關注 |

> **NVMe 特別注意**：`Disk Busy%` 對 NVMe 意義有限（只要 Queue 不空就計時），應以 **Queue Depth** 作為主要飽和指標。
> device name 含 `nvme` 者為 NVMe SSD，`sd` 開頭者為 SATA/SAS HDD 或 SSD。

### 網路速度

| 狀態 | 條件 | MySQL 影響 |
|------|------|-----------|
| ✅ 正常 | ≥ 10 Gbps | 複製與查詢回應不受限 |
| ⚠️ 注意 | 1 Gbps | 高並發複製環境需確認 replication lag |
| ❗ 警告 | < 1 Gbps | 網路可能成為複製或大量查詢的瓶頸 |

---

## 主機資源 vs DB 效能交叉分析

| 主機指標 | DB 指標 | 可能瓶頸 | 建議 |
|---------|---------|---------|------|
| CPU 高 | Threads Running 高 | 慢查詢消耗 CPU | 優化 SQL，加索引 |
| Memory 高 | Buffer Pool Hit Rate 低 | Buffer pool 設太大 OOM 或太小不夠用 | 調整 innodb_buffer_pool_size |
| Disk Read 高 | Buffer Pool Hit Rate 低 | Buffer pool 不足 | 調大 buffer pool |
| Disk Write 高 | Row Lock Waits 高 | 熱點寫入 + 鎖爭用 | 查熱點 SQL，考慮分表或批次寫入 |
| CPU 正常、Disk 正常 | Threads Running 高 | 鎖等待，執行緒卡住但不消耗資源 | 查 deadlock，找長事務 |
