# WBS-4.2.1 高保真设计（编码契约）· 性能测试数据集与脚本

> 版本：**V1.0（✅ 2026-12-05 编排师回复"全部按建议" = Q0~Q9 全采 A + D1 不拆分，一次确认生效 = 编码契约即时生效；实现与本契约不一致 = 打回项）**
> 上游：任务卡 `docs/tasks/WBS-4.2.1-性能测试数据集与脚本-2026-12-05.md`（Q0~Q9 + D1）、lofi `-lofi.md`
> 锚点：WBS `docs/C-TDS项目总体实施计划与WBS.md:361`；`docs/03-C-TDS项目研发章程与开发规范.md:430`；DB-150 / DB-40；ADR-018 V1.14

---

## §1 资产清单与落点（本卡全部改动）

| # | 类型 | 路径 | 动作 |
| --- | --- | --- | --- |
| 1 | 数据集脚本（改） | `scripts/benchmark/catalog-cleanup.sql` | 增段内非基准行计数 + 删除条件收敛到基准标记域（DB-40） |
| 2 | 执行器（新） | `scripts/benchmark/bench-db.ps1` | `seed` / `verify` / `cleanup` 三子命令；库白名单守卫；守卫强制中止 |
| 3 | 加压脚本（新） | `scripts/benchmark/load-ramp.ps1` | 阶梯加压 + 指标统计 + JSON 输出 |
| 4 | 基线报告（新） | `docs/reports/WBS-4.2.1-性能基线报告-<yyyy-MM-dd>.md` | 入库证据 |
| 5 | 执行手册（新） | `docs/manuals/WBS-4.2.1-性能压测执行手册.md` | 业务照着跑 |
| 6 | 文档（改） | 任务卡 §六 / 台账 DB-40·DB-150·DB-151 / 开发日志 | 回填 |

**零改动面（硬约束）**：`services/**/src/main/**`、前端 `src/**`、`scripts/gates/**`、`pom.xml`、`db/migration/**`、既有 4 个基准测试类（阈值/轮次/断言零改动）。

---

## §2 数据集契约（D1）

### 2.1 口径（不变）

| 项 | 值 | 来源 |
| --- | --- | --- |
| 资源 / 产品行数 | 10,000 / 10,000（1:1） | `catalog-seed.sql:6` |
| 空间段 | `990001~990004`（4 段 × 2,500） | `:5,7` |
| 关键词命中 | 恰 2,000 行（`n MOD 5 = 0`） | `:58-59` |
| 类目 | 24 类 `ELT` 轮转，误差 ≤1 | `:40-43,65-70` |
| 标记域 | `data_no LIKE 'DSBENCH%'`、`name/normalized_name LIKE '基准资源-%'`、`product_name LIKE '基准产品-%'`、owner/provider `bench-*` | `:32-36,57,63` |

### 2.2 `bench-db.ps1` 接口

```
pwsh -File scripts/benchmark/bench-db.ps1 -Command seed|verify|cleanup
    -DbHost <h> -DbPort <p> -DbName <ctds_bench_catalog> -DbUser <u> -DbPassword <env:CTDS_BENCH_DB_PASSWORD>
    [-SpaceBase 990001] [-RowTotal 10000] [-PerSpace 2500]
```

- **库白名单（硬）**：`DbName` 必须匹配 `^ctds_bench_[a-z0-9_]+$`，否则立即 `exit 2`（不建连接）。禁止 `ctds_catalog` / `ctds_subject` / 任何非 `ctds_bench_` 库。
- **口令通道**：只从环境变量读，**不接受命令行明文口令**（红线 7）；缺变量即 `exit 2`。
- `seed`：读取 `catalog-seed.sql` → 替换三个占位 → 按 `;` 切分逐条执行（沿两个基准类既有做法：去 `--` 注释行）。
- `verify`：执行 §2.3 四断言，输出 JSON（`datasets/products/keywordHit/categorySpreadMaxDeviation`）+ 人读表；任一不符 `exit 1`。
- `cleanup`：先跑守卫（§4），守卫通过才执行删除，删后核验 0 行；守卫不通过 `exit 3` 且**零删除**。

### 2.3 校验断言（verify，全部必过）

| # | 断言 | 期望 |
| --- | --- | --- |
| A1 | `COUNT(*) FROM dataset WHERE space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@+3` | `= 10000` |
| A2 | 段内 `data_product` 计数 | `= 10000` |
| A3 | `intro LIKE '%基准检索关键词%'` 且段内 | `= 2000` |
| A4 | 24 类目各自计数与 `10000/24` 的最大偏差 | `<= 1` |

---

## §3 阶梯加压脚本契约（D2）

### 3.1 接口

```
pwsh -File scripts/benchmark/load-ramp.ps1
    -BaseUrl http://localhost:8084 -Path /api/v1/data-products -Query "keyword=基准检索关键词&pageNum=1&pageSize=10"
    -Subject <bench subjectNo> -Roles catalog.read
    [-Levels 1,5,10,25,50] [-DurationSeconds 30] [-MaxSamplesPerLevel 300]
    [-WarmupRequests 20] [-Repeat 3] [-TimeoutSeconds 10]
    [-OutFile build-output/w421-bench/ramp-<yyyyMMdd-HHmmss>.json]
```

- **端点白名单**：`-Path` 只允许 `/api/v1/data-products` 与 `/api/v1/catalog/semantic-search`（语义检索改用 `-Query "q=基准检索关键词&pageNum=1&pageSize=10"`）；其它路径 `exit 2`。
- **主机白名单**：`-BaseUrl` 主机必须为 `localhost` / `127.0.0.1`，否则 `exit 2`（演示/生产零触碰）。
- **身份头**：`X-Ctds-Subject` / `X-Ctds-Roles`；权限点由 `-Roles` 显式传（默认 `catalog.read`）。
- `-Repeat 1..3`：每级重复次数，取每次的 P95，报告同时给"中位 P95"与"最差 P95"。

### 3.2 加压模型（逐级，级内并发恒定）

1. 每级开始前：发送 `-WarmupRequests` 个请求并**丢弃统计**（同时用于 JIT / 连接池预热）。
2. 正式计时：`-Levels` 中每个并发数 `C` 起 `C` 个异步循环，持续 `-DurationSeconds` 或累计 `-MaxSamplesPerLevel` 个样本（先到者止）。
3. 采样：每个请求记录 `startTicks` / `elapsedMs` / `statusCode` / `bodyCode`；**失败定义** = `statusCode != 200` 或响应体 `code != "0"`。
4. 指标（每级每次重复）：`samples`、`errorRate = failed/samples`、`p50Ms`、`p95Ms`、`p99Ms`、`tps = samples/实际耗时秒`。百分位口径 = 最近秩法（`sorted[ceil(p*n)-1]`），在报告中写明。
5. **错误率护栏**：某级 `errorRate > 5%` 时，该级标注 `unstable:true`，并在报告结论中显著提示"该级结论不可用于容量判断"（不静默）。

### 3.3 输出 JSON schema（稳定字段，供复算）

```json
{
  "card": "WBS-4.2.1",
  "generatedAt": "2026-12-05T15:46:00+08:00",
  "target": { "baseUrl": "...", "path": "...", "query": "...", "subject": "...", "roles": "catalog.read" },
  "params": { "levels": [1,5,10,25,50], "durationSeconds": 30, "maxSamplesPerLevel": 300,
              "warmupRequests": 20, "repeat": 3, "timeoutSeconds": 10 },
  "boundary": { "pressureSource": "same-host-async-httpclient", "steadyState": false,
                "longRun": false, "distributed": false, "note": "客户端与服务同机；非长稳压测" },
  "levels": [
    { "concurrency": 5, "repeatIndex": 1, "samples": 300, "failed": 0, "errorRate": 0.0,
      "p50Ms": 0, "p95Ms": 0, "p99Ms": 0, "tps": 0.0, "durationSeconds": 0.0, "unstable": false }
  ],
  "summary": [ { "concurrency": 5, "p95MedianMs": 0, "p95WorstMs": 0, "tpsMedian": 0.0, "errorRateMax": 0.0 } ]
}
```

### 3.4 退出码

| 码 | 含义 |
| --- | --- |
| 0 | 全部级完成（**不代表达标**，达标判定在报告，不是脚本） |
| 2 | 参数/白名单/口令通道违规 |
| 3 | 目标服务不可达或首个预热请求即失败 |
| 4 | 结果 JSON 写盘失败 |

### 3.5 与 DB-150 的关系（重要）

脚本只产出数字；**是否 ≤500ms 由报告判定**。脚本内**不设** 500ms 硬断言（否则等于把墙钟判定塞回脚本，重演 DB-145）。

---

## §4 清理守卫契约（D1，DB-40 兑现）

### 4.1 `catalog-cleanup.sql` 改造（只报数 + 标记域收敛）

```sql
-- ① 守卫：段内非基准行计数（三项均必须为 0，否则执行器中止）
SELECT COUNT(*) AS non_benchmark_datasets FROM dataset
WHERE space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND (data_no NOT LIKE 'DSBENCH%' OR name NOT LIKE '基准资源-%');

SELECT COUNT(*) AS non_benchmark_products FROM data_product p
JOIN dataset d ON p.dataset_id = d.id
WHERE d.space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@ + 3
  AND p.product_name NOT LIKE '基准产品-%';

-- ② 删前报数（仅标记域）
-- ③ 删除：data_product / 依赖表（product_embedding、product_favorite、product_subscription、
--    product_interaction_log、product_action_log）按标记域 + 段边界双条件；最后删 dataset
-- ④ 删后核验：段内 dataset / data_product 均必须为 0
```

### 4.2 执行器强制语义（`bench-db.ps1 -Command cleanup`）

1. 先跑 §4.1-① → 任一项 `> 0`：打印明细并 `exit 3`，**一条删除语句都不执行**；
2. 再跑删前报数 → 打印将删除规模（人可核对）；
3. 执行删除 → 删后核验；
4. 核验非 0：`exit 4`，提示"清理未完成，禁止收工"。

### 4.3 红相用例（测试先行，可复现）

| # | 构造 | 期望 |
| --- | --- | --- |
| T1 | 段内插入 1 行非基准资源（`data_no='DSEXTRA...'`） | cleanup `exit 3`，段内行数不变 |
| T2 | 正常基准段 | cleanup `exit 0`，删后段内 0 行，段外行数不变 |
| T3 | 库名 `ctds_catalog` | 任意子命令 `exit 2`（白名单拦截） |
| T4 | 缺 `CTDS_BENCH_DB_PASSWORD` | `exit 2` |
| T5 | seed → verify | 四断言全过（§2.3） |

---

## §5 真链环境与前置检查（D3）

### 5.1 环境组成（与演示环境物理隔离）

| 组件 | 要点 |
| --- | --- |
| 库 | `ctds_bench_catalog` / `ctds_bench_subject`（专用；Flyway 自动建表） |
| 服务 | `subject-service`（8080 段内独立端口）+ `catalog-service`（独立端口，建议 18084），均 `CTDS_DB_URL` 指向 bench 库 |
| 资格门 | catalog → `ctds.catalog.subject.base-url` 指向 bench subject；bench 库内造 **1 个 `ADMITTED` 主体**（SQL 直造，仅 bench 库） |
| 压力源 | 同机 `load-ramp.ps1` |

### 5.2 前置检查项 P1~P8（编码段第一动作，逐项实测留痕）

| # | 检查 | 不成立时 |
| --- | --- | --- |
| P1 | 工作树 clean / 分支已开 / `main == origin/main` | 停止，报告编排师 |
| P2 | Docker 可用、MySQL 容器在跑（bench 库可建） | 停；如实登记（不得虚构数字） |
| P3 | `ctds_bench_*` 两库可建、Flyway 迁移成功 | 停；查迁移脚本与账号权限 |
| P4 | bench 主体可造且 `GET /api/v1/subject/internal/subjects/{no}/admission` 返回 `ADMITTED` | 停；不得以 stub 冒充实测（会在报告标注降级） |
| P5 | 两个服务起线、健康探针 200、端口与演示端口不冲突 | 停；换端口重试一次后报告 |
| P6 | R6 真链 `200` 且 `totalRows=10000`、关键词命中 `2000` | 停；超 2 次即落盘 |
| P7 | 语义检索腿可用（`-Dctds.bench=true` 容器口径 + 真链口径各一次） | 语义腿不可用则**如实标注"仅关键词腿"**，不虚报 |
| P8 | 演示库连接数零（比对 bench 与演示端口/库名） | 立即停止并上报（红线） |

### 5.3 起线命令（写入执行手册与报告附录）

- 口令一律环境变量（`CTDS_DB_PASSWORD` / `CTDS_BENCH_DB_PASSWORD`），**不写进任何文件**；
- 端口、库名、`CTDS_CATALOG_SUBJECT_BASEURL`（对应 `ctds.catalog.subject.base-url`）在手册中给出可直接复制的命令；
- 收工 = 停两个进程 + 保留 bench 库（便于复跑），不删库。

---

## §6 基线报告契约（D4）

章节固定（缺章 = 未完成）：

1. **结论速览**（业务语言 3 行：基线 P95、是否 ≤500ms、可否用作后续包的对照）
2. **环境与数据**（机器、库、端口、服务版本、数据集四断言结果、主体编号来源）
3. **加压参数**（梯度、时长、预热、重复次数、超时、百分位口径）
4. **逐级明细表**（`并发 | 样本 | P50 | P95 | P99 | TPS | 错误率 | 中位/最差`）
5. **口径与局限**（同机压力源、非长稳、非分布式、容器口径与真链口径分列）
6. **未达标处置**（若未达标：转 4.2.4，附初步观察；不得改断言）
7. **证据路径**（原始 JSON 文件名与关键字段；`-Dctds.bench=true` 容器口径结果路径）

---

## §7 正式性能门槛（DB-150 承接，逐字）

见任务卡 §五-⑥（与本文件同一文本，不得两处不一致）。要点：稳态环境 + 预热丢弃 + 重复取样 ≥3 次 + 10k P95 ≤500ms + `-Dctds.bench=true` 可复现 + 未达标如实登记转 4.2.4。

---

## §8 门禁与 CI 边界（零改动申辩）

- `scripts/gates/**` 零改动：不新增阶段、不改 `stages.benchmark`（维持 `PENDING-MANUAL`）、不改阈值/扫描面/五态语义；
- 加压脚本**不入 CI / 不入门禁**（耗时与环境不可控）；
- 本卡产出的性能数字**只作证据**，任何情况下不得回填为门禁判定项（DB-145 教训）；
- 关键词基准的墙钟断言仍在常态面 → 本卡不改，登记 **DB-151**。

---

## §9 异常与边界

| 场景 | 契约行为 |
| --- | --- |
| 服务未起 / 预热请求失败 | `exit 3`，报告不生成（不产出空报告） |
| 资格门 UNAVAILABLE | 停止加压，如实登记"资格门不可用"，**不得用 MockMvc 数字冒充真链** |
| 某级错误率 >5% | 该级标 `unstable`，结论区显著提示 |
| 段内非基准行 >0 | cleanup `exit 3` 且零删除（DB-40 核心） |
| 库名/路径/主机不在白名单 | `exit 2` |
| 结果写盘失败 | `exit 4` |
| 语义腿不可用 | 报告标注"仅关键词腿"，并登记待补项 |

---

## §10 交付自检映射（规格 → 设计 → 用例 → 手册）

| WBS 行 361 元素 | 本卡承载 | 验证方式 |
| --- | --- | --- |
| 万级目录数据集 | §2（复用 + verify 四断言） | `bench-db.ps1 verify` |
| 阶梯加压脚本 | §3（5 级梯度 + 预热 + 重复取样 + JSON） | `load-ramp.ps1` 实跑 |
| 基线报告 | §6（七章固定） | `docs/reports/` 入库文件 |
| DB-150 门槛 | §7 | 报告结论行 + 台账关闭 |
| DB-40 守卫 | §4（T1~T5） | 红相 T1 中止证据 |
