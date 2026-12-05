# WBS-4.2.1 高保真设计（编码契约）· 性能测试数据集与脚本

> 版本：**V1.1（✅ 2026-12-05 编排师回复"1.确认；2.确认" = 全处置修复批 + 证据重跑留真凭 → 本版为 4 视角评审循环 1 的契约回改，自确认起生效；实现与本契约不一致 = 打回项）**
> 版本历史：V1.0（2026-12-05"全部按建议" = Q0~Q9 全采 A + D1 不拆分）→ **V1.1（回改 12 项，逐项见文末"V1.1 修订记录"）**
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
    -DbName <ctds_bench_catalog> -DbUser <u>            # 库名白名单（硬）
    [-DbHost 127.0.0.1] [-DbPort 3306]                  # 容器内端点（见"执行通道"）
    [-DbContainer <sc-mysql>]                           # env CTDS_BENCH_DB_CONTAINER 优先
    [-SpaceBase 990001] [-RowTotal 10000] [-PerSpace 2500]
    [-OutFile build-output/w421-bench/verify-<ts>.json] # 仅 verify 使用
    口令：只从 env CTDS_BENCH_DB_PASSWORD 读（无 -DbPassword 参数；红线 7）
```

- **库名白名单（硬）**：`DbName` 必须匹配 `^ctds_bench_[a-z0-9_]+$`，否则立即 `exit 2`（不建连接）。禁止 `ctds_catalog` / `ctds_subject` / 任何非 `ctds_bench_` 库。
- **主机与容器白名单（硬，V1.1 新增）**：`-DbHost` 必须为 `localhost` / `127.0.0.1`；`-DbContainer` 必须匹配 `^[A-Za-z0-9][A-Za-z0-9_.-]{0,62}$` 且经 `docker inspect` 确认在运行，否则 `exit 2`（不建连接、不发流量）。理由：容器内 mysql 客户端可被指向任意主机，口令会随之发往该端点。
- **口令通道**：只从环境变量读，**不接受命令行明文口令**（红线 7）；缺变量即 `exit 2`；`docker exec -e MYSQL_PWD` **不带值**（从 CLI 环境继承，argv 零明文）。
- **执行通道（V1.1 明确）**：本机无 mysql 客户端，SQL 经 `docker exec -i -e MYSQL_PWD <container> mysql -h <DbHost> -P <DbPort> -u <u> -N -B --default-character-set=utf8mb4 <DbName>` 送入容器内客户端；故 `-DbHost/-DbPort` 是**容器内**端点（默认即容器自身 `127.0.0.1:3306`）。
- `seed`：读取 `catalog-seed.sql` → 替换三个占位 → 去 `--` 注释行 → 按 `;` 切分后**单会话批量执行**（V1.1 修正：保留 `SET SESSION cte_max_recursion_depth` 等会话变量，逐条独立会话会丢失）；mysql 非 0 → `exit 1`。
- `verify`：执行 §2.3 四项断言（A4 含两项条件：类目行数 = 24 且偏差 ≤1），输出 JSON（`datasets/products/keywordHit/categorySpreadMaxDeviation/categoryCount`）+ 人读表；任一不符 `exit 1`。
- `cleanup`：先跑守卫（§4），守卫通过才执行删除；删除批在**单会话事务**内执行（中途失败整批回滚 → `exit 1`）；删后核验 0 行（含孤儿行）；守卫不通过 `exit 3` 且**零删除**。
- **退出码（统一表，V1.1）**：`0` 成功；`1` seed/verify 断言失败、或删除批执行失败（已回滚）；`2` 参数 / 库名·主机·容器白名单 / 口令通道违规；`3` 守卫中止（零删除）或执行通道不可用（docker / 容器不可用）；`4` 删后核验非 0 或结果 JSON 写盘失败。

### 2.3 校验断言（verify，全部必过）

| # | 断言 | 期望 |
| --- | --- | --- |
| A1 | `COUNT(*) FROM dataset WHERE space_id BETWEEN @SPACE_BASE@ AND @SPACE_BASE@+3` | `= 10000` |
| A2 | 段内 `data_product` 计数 | `= 10000` |
| A3 | `intro LIKE '%基准检索关键词%'` 且段内 | `= 2000` |
| A4 | 类目分组行数 **且** 各类目计数与 `10000/24` 的最大偏差 | `= 24` **且** `<= 1`（分组为空 / 不足 24 类判 FAIL——V1.1 封死"空结果偏差 0.0 判 PASS"的真空通过路径） |

---

## §3 阶梯加压脚本契约（D2）

### 3.1 接口

```
pwsh -File scripts/benchmark/load-ramp.ps1
    -BaseUrl http://127.0.0.1:18084 -Path /api/v1/data-products -Query "keyword=基准检索关键词&pageNum=1&pageSize=10"
    -Subject <bench subjectNo> -Roles provider
    [-Levels 1,5,10,25,50] [-DurationSeconds 30] [-MaxSamplesPerLevel 300]
    [-WarmupRequests 20] [-Repeat 3] [-TimeoutSeconds 10]
    [-OutFile build-output/w421-bench/ramp-<yyyyMMdd-HHmmss>.json]
```

- **端点白名单**：`-Path` 只允许 `/api/v1/data-products` 与 `/api/v1/catalog/semantic-search`（语义检索改用 `-Query "q=基准检索关键词&pageNum=1&pageSize=10"`）；其它路径 `exit 2`。
- **主机白名单**：`-BaseUrl` 主机必须为 `localhost` / `127.0.0.1`，否则 `exit 2`（演示/生产零触碰；示例端口取 **18084** = 真链 bench 端口，不得用演示端口）。
- **禁用重定向（V1.1 新增）**：所有 HttpClient 设 `AllowAutoRedirect = false`；301/302 等按失败样本计（防止身份头被 302 带往白名单外主机）。
- **身份头**：`X-Ctds-Subject` / `X-Ctds-Roles`；`-Roles` 是**角色名**（由 `common` 角色→权限映射解析），默认 **`provider`**（bench 主体承担 provider 角色、持有 `catalog.read`）。**不得把权限点当角色传**——`catalog.read` 作为角色解析为空集 → 403 → 会被误判为"目标不可达"（V1.1 修正）。
- `-Repeat 1..3`：每级重复次数，取每次的 P95，报告同时给"中位 P95"与"最差 P95"。

### 3.2 加压模型（逐级，级内并发恒定）

1. **每次重复开始前**（V1.1 修正：非"每级一次"）：发送 `-WarmupRequests` 个请求并**丢弃统计**（同时用于 JIT / 连接池预热）；**首个预热请求失败 → `exit 3`**（目标不可达判定），其余预热失败仅告警计数（不静默）。
2. 正式计时：每个并发数 `C` 起 `C` 个**线程**（ThreadJob，各自独立 `SocketsHttpHandler` + 同步 `HttpClient.Send`；V1.1 明确实现机制，不称"异步并发"）。每槽采样上限 `ceil(-MaxSamplesPerLevel / C)`，级总样本 `≤ C × ceil(...)`（`-MaxSamplesPerLevel` 被 `C` 整除时恰为 300，非整除时上取整）；持续 `-DurationSeconds` 或达每槽上限（先到者止）。
3. 采样：每个请求记录 `startTicks` / `elapsedMs` / `statusCode` / `bodyCode`；**失败定义** = `statusCode != 200` 或响应体 `code != "0"`。
4. 指标（每级每次重复）：`samples`、`errorRate = failed/samples`、`p50Ms`、`p95Ms`、`p99Ms`、`tps = samples/实际耗时秒`。百分位口径 = 最近秩法（`sorted[ceil(p*n)-1]`），在报告中写明。
5. **错误率护栏（V1.1 强化）**：某级 `errorRate > 5%` → 该级标 `unstable:true` **且** 脚本在写出 JSON 后以 `exit 5` 退出（结果可用、但该次测量不得用于容量/达标判断）；报告结论区须显著提示"该级结论不可用于容量判断"（不静默、不改写为通过）。

### 3.3 输出 JSON schema（稳定字段，供复算）

```json
{
  "card": "WBS-4.2.1",
  "generatedAt": "2026-12-05T15:46:00+08:00",
  "target": { "baseUrl": "...", "path": "...", "query": "...", "subject": "...", "roles": "provider" },
  "params": { "levels": [1,5,10,25,50], "durationSeconds": 30, "maxSamplesPerLevel": 300,
              "warmupRequests": 20, "repeat": 3, "timeoutSeconds": 10,
              "percentileMethod": "nearest-rank sorted[ceil(p*n)-1]", "warmupScope": "per repeat (discarded)" },
  "boundary": { "pressureSource": "same-host-multithread-httpclient", "steadyState": false,
                "longRun": false, "distributed": false, "note": "客户端与服务同机；非长稳压测" },
  "levels": [
    { "concurrency": 5, "repeatIndex": 1, "samples": 300, "failed": 0, "errorRate": 0.0,
      "p50Ms": 0, "p95Ms": 0, "p99Ms": 0, "tps": 0.0, "durationSeconds": 0.0, "unstable": false }
  ],
  "summary": [ { "concurrency": 5, "p95MedianMs": 0, "p95WorstMs": 0, "tpsMedian": 0.0, "errorRateMax": 0.0 } ]
}
```

> **局限（V1.1 登记）**：`levels[]` 只落聚合指标、不落原始样本数组，故 P95 等分位**不能**由 JSON 重算，只能复算 `summary` 聚合（中位/最差/TPS 中位/错误率最大）。原始样本留存登记为跟踪项（承接 = 4.2.4 或后续压测包）。

### 3.4 退出码

| 码 | 含义 |
| --- | --- |
| 0 | 全部级完成且无 `unstable` 级（**不代表达标**，达标判定在报告，不是脚本） |
| 2 | 参数 / 白名单 / 口令通道违规 |
| 3 | 目标服务不可达（探测失败或**首个预热请求失败**）、运行期无样本、或 ThreadJob 模块缺失 |
| 4 | 结果 JSON 写盘失败 |
| 5 | 结果已写出，但至少一级 `errorRate > 5%`（`unstable`；本次测量不得用于容量/达标判断） |

### 3.5 与 DB-150 的关系（重要）

脚本只产出数字；**是否 ≤500ms 由报告判定**。脚本内**不设** 500ms 硬断言（否则等于把墙钟判定塞回脚本，重演 DB-145）。

---

## §4 清理守卫契约（D1，DB-40 兑现）

### 4.1 `catalog-cleanup.sql` 改造（只报数 + 标记域收敛）

```sql
-- ① 守卫：段内非基准行计数（三项均必须为 0，否则执行器中止）
--    a 段内非基准资源：data_no NOT LIKE 'DSBENCH%' OR name NOT LIKE '基准资源-%'
--    b 段内非基准产品：product_name NOT LIKE '基准产品-%'
--    c 段内孤儿产品（V1.1 新增）：product_name IS NULL 或 dataset_id 悬空（LEFT JOIN dataset 为空）
-- ② 删前报数（仅标记域 + 段边界）
-- ③ 删除（单会话事务内，V1.1 新增）：product_embedding / product_favorite / product_subscription /
--    product_interaction_log / product_action_log / dataset_action_log（按 dataset_id 回连段边界）
--    → data_product → dataset；全部"段边界 + 基准标记"双条件
-- ④ 删后核验（三项均必须为 0）：段内 dataset / 段内产品 / 段内孤儿产品（LEFT JOIN 口径）
```

- **依赖表覆盖（六张，V1.1 补 `dataset_action_log`）**：五张产品依赖表（`product_embedding` / `product_favorite` / `product_subscription` / `product_interaction_log` / `product_action_log`）+ 资源动作留痕 `dataset_action_log`（按 `dataset_id` 回连段边界，避免留孤儿行）。
- **已登记边界**：`dataset_name_lock` **不纳入**删除——该表无基准标记列，且 `catalog-seed.sql` 走 SQL 直插不写该表（不产生锁行，孤儿风险为零）；若将来改用应用层注册造数，须同步补该表（登记为已知边界，不做静默假设）。
- **事务（V1.1 新增）**：删除批在 `START TRANSACTION … COMMIT` 内执行；任一条失败 → 整批回滚 + `exit 1`，不存在"删了一半"。守卫批与删除批分两个会话执行（守卫批不含任何 DELETE）。
- **幂等**：对已清空的段重复执行 `cleanup` → 报数 0/0、无 DELETE 命中、`exit 0`。

### 4.2 执行器强制语义（`bench-db.ps1 -Command cleanup`）

1. 先跑 §4.1-① → 任一项 `> 0`：打印明细并 `exit 3`，**一条删除语句都不执行**；
2. 再跑删前报数 → 打印将删除规模（人可核对）；
3. 执行删除（事务）→ 删后核验（三项）；删除批 mysql 失败 → 整批回滚 + `exit 1`；
4. 核验非 0：`exit 4`，提示"清理未完成，禁止收工"。

### 4.3 用例（红相/绿相，测试先行，可复现）

| # | 构造 | 期望 |
| --- | --- | --- |
| T1 | 段内插入 1 行非基准资源（`data_no='DSEXTRA...'`） | cleanup `exit 3`，段内行数不变 |
| T2 | 正常基准段 | cleanup `exit 0`，删后段内 0 行，段外行数不变 |
| T3 | 库名 `ctds_catalog` | 任意子命令 `exit 2`（白名单拦截） |
| T4 | 缺 `CTDS_BENCH_DB_PASSWORD` | `exit 2` |
| T5 | seed → verify | 四项断言全过（§2.3；A4 含两项条件：类目行数 = 24 且偏差 ≤1） |
| T6 | T2 之后再跑一次 cleanup（空段） | `exit 0`、报数 0/0（幂等，V1.1 新增） |
| T7 | 段内产品 `product_name` 置空 / 悬空（构造孤儿） | cleanup `exit 3` 且零删除（孤儿守卫，V1.1 新增） |

---

## §5 真链环境与前置检查（D3）

### 5.1 环境组成（与演示环境物理隔离）

| 组件 | 要点 |
| --- | --- |
| 库 | `ctds_bench_catalog` / `ctds_bench_subject`（专用；Flyway 自动建表） |
| 服务 | `subject-service`（**18080**，V1.1 修正：不得用演示端口 8080）+ `catalog-service`（**18084**），均 `CTDS_DB_URL` 指向 bench 库 |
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
2. **环境与数据**（机器、库、端口、服务版本、数据集四项断言结果（A4 双条件）、主体编号来源、**稳态前提**："无其它长任务并行"）
3. **加压参数**（梯度、时长、每级预热、重复次数、**每腿测量次数口径 = 级数 × 重复次数**、超时、百分位口径）
4. **逐级明细表**（`并发 | 样本 | P50 | P95 | P99 | TPS | 错误率 | 中位/最差`；行数必须 = 级数 × 重复次数，5 级 × 3 重复 = **15 行/腿**）
5. **口径与局限**（同机压力源、非长稳、非分布式、容器口径与真链口径分列、`levels[]` 无原始样本不可重算分位）
6. **未达标处置**（若未达标：转 4.2.4，附初步观察；不得改断言；门槛⑥"`-Dctds.bench=true` 可复现"子项若未兑现，须在此章显式登记为缺口 + 可核证据路径）
7. **证据路径**（原始 JSON 文件名与关键字段；容器口径结果路径**必须指向实际存在的文件**——不得保留未留存文件名；无产物时写"未留存 + 手册复跑命令"）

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
| 服务未起 / 探测失败 / **首个预热请求失败** | `exit 3`，报告不生成（不产出空报告） |
| 资格门 UNAVAILABLE | 停止加压，如实登记"资格门不可用"，**不得用 MockMvc 数字冒充真链** |
| 某级错误率 >5% | 该级标 `unstable`，JSON 落盘后 `exit 5`；结论区显著提示 |
| 段内非基准行 >0 / 孤儿产品 >0 | cleanup `exit 3` 且零删除（DB-40 核心） |
| 库名 / 路径 / 主机 / 容器不在白名单 | `exit 2` |
| 删除批执行失败 | 整批回滚 + `exit 1`（不存在"删了一半"） |
| 删后核验非 0 / 结果写盘失败 | `exit 4` |
| 语义腿不可用 | 报告标注"仅关键词腿"，并登记待补项 |

---

## §10 交付自检映射（规格 → 设计 → 用例 → 手册）

| WBS 行 361 元素 | 本卡承载 | 验证方式 |
| --- | --- | --- |
| 万级目录数据集 | §2（复用 + verify 四项断言，A4 双条件） | `bench-db.ps1 verify` |
| 阶梯加压脚本 | §3（5 级梯度 + 每重复预热 + 重复取样 + JSON） | `load-ramp.ps1` 实跑 |
| 基线报告 | §6（七章固定） | `docs/reports/` 入库文件 |
| DB-150 门槛 | §7 | 报告结论行 + 台账关闭 |
| DB-40 守卫 | §4（T1~T7） | 红相 T1 中止 + T7 孤儿守卫 + T6 幂等 |

---

## V1.1 修订记录（评审循环 1 回改，2026-12-05 编排师"1.确认；2.确认"）

| # | 条款 | 回改内容 | 来源 |
| --- | --- | --- | --- |
| R1 | §2.2 | 参数表改为实现实际参数（删 `-DbPassword`，补 `-DbContainer/-OutFile`）；明写 `docker exec` + 容器内 mysql 通道与"容器内端点"语义；新增主机/容器白名单；seed 改"单会话批量"；新增 bench-db 退出码统一表（含 1/3/4 双义） | ①P2-2 / ③P3 / ②P2-1 |
| R2 | §2.3 / §4.1 | A4 补第二条件"类目行数 = 24"（断言仍四条，封死空结果真空通过）；守卫加"段内孤儿产品"第三项；删后核验加孤儿查询 | ④P2-4 / ④P2-5 |
| R3 | §4.1-§4.3 | 补第六张依赖表 `dataset_action_log`；`dataset_name_lock` 登记为已知边界；删除批事务化（失败整批回滚 `exit 1`）；新增 T6 幂等 / T7 孤儿守卫用例 | ①P2-1 / ②P3 / ④P2-8 |
| R4 | §3.1 | 示例端口改 18084；`-Roles` 默认 `catalog.read` → **`provider`**（角色名非权限点）；新增"禁用 HTTP 重定向" | ③P2-2 / ②P2-2 |
| R5 | §3.2 | 预热粒度改"每次重复前"；明确"每槽 ceil(总量/并发)"；明确实现为多线程 + 同步 `HttpClient.Send`（不称异步）；首个预热失败即 `exit 3` | ①P2-3 / ①P3×2 |
| R6 | §3.2-5 / §3.4 | 新增退出码 `5`（`unstable` 级存在）；错误率护栏从"仅标注"升级为"JSON 落盘后 exit 5" | ④P2-6 |
| R7 | §3.3 | `target.roles` 示例改 `provider`；`pressureSource` 改 `same-host-multithread-httpclient`；新增 `levels[]` 无原始样本不可重算分位的局限登记 | ①P3 / ④P2-7 |
| R8 | §5.1 | subject 端口 8080 → **18080**（演示端口不得用于 bench 示例） | ③P3 |
| R9 | §6 | 章 2 补"稳态前提：无其它长任务并行"；章 3 补"每腿测量次数 = 级数 × 重复次数"；章 4 明写"15 行/腿"；章 6 补门槛⑥复现缺口的登记义务；章 7 要求证据路径必须指向实际存在文件 | ①P2-4 / ①P2-5 / ④P2-2 |
| R10 | §9 | 异常表与上述回改对齐（exit 5 / 删除批回滚 exit 1 / 孤儿守卫） | 一致化 |
