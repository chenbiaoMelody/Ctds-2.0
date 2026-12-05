# WBS-4.2.1 性能基线报告（2026-12-05）

> 任务卡：`docs/tasks/WBS-4.2.1-性能测试数据集与脚本-2026-12-05.md`；编码契约：`docs/designs/WBS-4.2.1-hifi.md` **V1.1**
> 正式门槛文本：任务卡 §五-⑥（DB-150 承接，逐字）
> 本报告**只出基线，不出调优结论**；任何情况下不因数字不好看而减少数据规模、减少轮次或放宽 500ms。
> **V1.1 修订（2026-12-05 评审修复批）**：取样次数口径 18 → **15/腿**（5 级 × 3 重复）；c=1 行 P50 区间改回 baseline 源；§三 删"60 秒"笔误并补稳态前提；§4.3 容器语义补齐实测 518ms 与 surefire 证据；§六 登记门槛⑥"mvn 复现产 JSON"子项缺口；§七 证据路径全部改为**实际存在**的文件（原 `precheck.log` / `w421-*-T1/T2/T2345.log` / `container-semantic-bench.log` 未留存，已删除）。

---

## 一、结论速览（业务语言三行）

1. **关键词检索（主压对象）：达标。** 1 万条目录、5 级并发（1/5/10/25/50 路）各跑 3 次 = **15 次取样**，全部零错误，**最差一次 P95 = 44.7 毫秒**（验收线 500 毫秒，余量约 11 倍）。
2. **语义检索（次压对象）：未达标（须转调优包 4.2.4）。** 5 路以上并发稳定在 215~360 毫秒（达标），但**单路串行口径不稳定**：两轮实测最差 P95 分别为 652.85 / 477.53 毫秒，按门槛"取最差"判 **未达标**；容器内 10k 稳态基准同样击穿 500 毫秒断言（同一方向）。
3. **可否作后续对照**：关键词腿数字可直接作为 4.2.4 调优对照基线；语义腿须先由 4.2.4 定位"单路反而比多路慢"的异常与容器口径超线根因，再谈达标。

---

## 二、环境与数据

| 项 | 事实 |
| --- | --- |
| 机器 | Windows 11 家庭版 中文版 10.0.26300；Intel Core i7-14650HX（16 核 / 24 线程）；内存 31.7 GB |
| 运行时 | JDK 17.0.12（服务）、PowerShell 7.7.0（加压器）、Maven 3.9.16 |
| 数据库 | MySQL **8.0.46**，容器 `sc-mysql`（宿主端口 3306 → 容器 3306） |
| 专用库 | `ctds_bench_catalog`（Flyway 迁移 6/6 成功）、`ctds_bench_subject`（Flyway 迁移 2/2 成功） |
| 服务 | `subject-service` 18080、`catalog-service` 18084（`--spring.profiles.active=mysql`，`CTDS_DB_URL` 指 bench 库，`CTDS_CATALOG_SUBJECT_BASEURL=http://127.0.0.1:18080`）；构件 = `2.0.0-SNAPSHOT`（2026-12-01 打包；服务源码最近一次提交 2026-11-28，本卡**零业务代码改动**） |
| 资格门 | catalog → subject 内部只读端点**真实 HTTP 往返**：`GET /api/v1/subject/internal/subjects/S20261205000999/admission` 返回 `{"code":"0","data":{"status":"ADMITTED"}}` |
| bench 主体来源 | **SQL 直造**（仅 bench 库）：`subject_no=S20261205000999`、`status=ADMITTED`；不是 Mock，也不是桩 |
| 数据集 | 段 `990001~990004`；资源 10000 / 产品 10000 / 关键词命中 2000 / 类目行数 24 / 类目偏差 0.67（**四项**断言、A4 含两项条件，见 `verify-20261205-194112.json`，verdict=PASS；基线执行当时为 `verify-20261205-183236.json`） |
| 演示库隔离 | 全程非 bench 库连接数 **0**；演示端口 8080/8084 监听数 **0**（修复批复跑留痕 `precheck-fix.log`；编码段原始 precheck 日志未留存） |
| 稳态前提 | 本次各级测量期间**无其它长任务并行**（未同时执行 mvn 构建 / 全仓门禁 / 容器基准） |

---

## 三、加压参数（两腿完全一致，逐级可比）

| 参数 | 值 |
| --- | --- |
| 并发梯度 | 1 / 5 / 10 / 25 / 50 |
| 每级时长 / 样本上限 | "**30 秒或 300 样本，先到者止**"（实际除语义单路外均先到 300 样本） |
| 预热 | 每级**每次重复前** **20 个请求丢弃**（含 JIT/连接池预热；首个预热失败即中止，退出码 3） |
| 重复取样 | 每级 **3 次**，**每腿 5 级 × 3 重复 = 15 次测量**；报告同列"中位 P95"与"最差 P95" |
| 超时 | 单请求 10 秒 |
| 百分位口径 | 最近秩法 `sorted[ceil(p*n)-1]` |
| 失败定义 | HTTP 状态 ≠ 200 或响应体 `code ≠ "0"`（含被禁用的重定向响应） |
| 错误率护栏 | 某级 > 5% 标 `unstable` 且脚本以退出码 5 结束（V1.1 强化）；本次两腿共 **30 次测量全部 0%** |
| 压力源 | 同机多线程 `HttpClient`（每并发槽一线程 + 独立连接池；客户端本身是压力上限）。**注**：§七 两份 baseline JSON 为 V1.0 产物，其 `pressureSource` 字段仍是旧标签 `same-host-async-httpclient`；V1.1 起新产物写 `same-host-multithread-httpclient`（`ramp-20261205-194529.json`）。数字与结论不受影响 |
| 身份口径 | `X-Ctds-Subject`=bench 主体号、`X-Ctds-Roles`=**角色名 `provider`**（非权限点 `catalog.read`） |

---

## 四、逐级明细

### 4.1 关键词腿 — `GET /api/v1/data-products?keyword=基准检索关键词&pageNum=1&pageSize=10`（命中 2000 行）

| 并发 | 样本/次 | P50 区间(ms) | P95 中位(ms) | P95 最差(ms) | P99 最大(ms) | TPS 中位 | 错误率 | 判定(≤500ms) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 300 | 22.8~28.4 | 32.44 | 37.61 | 45.15 | 38.83 | 0% | 达标 |
| 5 | 300 | 26.5~27.6 | 32.61 | 37.91 | 51.68 | 174.50 | 0% | 达标 |
| 10 | 300 | 25.5~26.4 | 30.80 | 33.14 | 44.92 | 368.83 | 0% | 达标 |
| 25 | 300 | 24.7~26.1 | 31.27 | 33.44 | 50.56 | 868.08 | 0% | 达标 |
| 50 | 300 | 24.3~24.5 | 40.72 | **44.70** | 54.10 | 1619.77 | 0% | 达标 |

**关键词腿判定值 = 最差 P95 44.70ms ≤ 500ms → 达标。**

### 4.2 语义检索腿 — `GET /api/v1/catalog/semantic-search?q=基准检索关键词&pageNum=1&pageSize=10`（total=10000，无相似度阈值）

| 并发 | 样本/次 | P50 区间(ms) | P95 中位(ms) | P95 最差(ms) | P99 最大(ms) | TPS 中位 | 错误率 | 判定(≤500ms) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 94~101 | 239.6~284.5 | 600.55 | **652.85** | 858.75 | 3.20 | 0% | **未达标** |
| 5 | 300 | 178.4~190.5 | 219.35 | 233.02 | 265.52 | 26.29 | 0% | 达标 |
| 10 | 300 | 178.7~179.4 | 210.80 | 231.58 | 249.24 | 53.68 | 0% | 达标 |
| 25 | 300 | 179.1~186.3 | 211.25 | 215.32 | 236.44 | 129.38 | 0% | 达标 |
| 50 | 300 | 175.6~252.3 | 311.91 | 360.44 | 421.47 | 168.59 | 0% | 达标 |

**语义腿 c=1 结论复现（同日第二轮，仅 1 级 × 3 重复）**：P95 最差 = **477.53ms**（r1 444.05 / r2 477.53 / r3 421.48），P50 233.7~331.8ms。

**语义腿判定值 = 两轮实测中的最差 P95 = 652.85ms > 500ms → 未达标（不因第二轮恰好 477ms 而改判）。**

### 4.3 容器内口径（`-Dctds.bench=true` / 常态基准，与真链分列，不混算）

| 口径 | 命令 | 结果 |
| --- | --- | --- |
| 关键词（5 场景 × 50 轮，MockMvc + 资格门桩） | `mvn -B -ntp -pl services/catalog-service -Dtest=CatalogSearchBenchmarkIntegrationTest test` | **BUILD SUCCESS**；五场景 P95 = 64 / 37 / 51 / 40 / 53ms（全量首页/类目子树/关键词命中/零命中/深翻页），阈值 PASS |
| 语义（1k×20 轮 + 10k×50 轮） | `mvn -B -ntp -pl services/catalog-service -Dtest=CatalogSemanticSearchBenchmarkIntegrationTest -Dctds.bench=true test` | **BUILD FAILURE**：`semanticSearchShouldStayWithinBudgetOnDemoScale` 在 `[10k 稳态 P95 ≤ 500ms（容器内口径）]` 断言失败（**110.1s**，Testcontainers MySQL 8 容器），**实测 P95 = 518ms > 500ms**（surefire 报告：`services/catalog-service/target/surefire-reports/com.ctds.catalog.CatalogSemanticSearchBenchmarkIntegrationTest.txt`，`Expecting 518L ≤ 500L`）；失败发生在写 JSON 之前，故本卡**无新 JSON 产物**（不虚构数字，该子项缺口见 §六） |

---

## 五、口径与局限（必读）

1. **客户端即压力源**：加压器与服务同机，`1~50 路`是本机客户端能力范围，**不代表服务容量上限**；本卡不承诺 4.2.2 的 1000 并发 / 4.2.3 的 2000 TPS。
2. **非长稳压测、非分布式**：每级 30 秒或 300 样本，不是 ≥1 小时稳态，也没有多机施压。
3. **两套口径分列**：真链（HTTP + 真实资格门 + 真实 MySQL）与容器内（MockMvc + 资格门桩 + Testcontainers）**不得混算**；本报告第 4.1/4.2 与 4.3 分开呈列。
4. **语义腿 total=10000** 属端点既定语义（无相似度阈值），与关键词腿"命中 2000"不是同一口径，不可横向比较。
5. **语义腿"单路比多路慢"**（c=1 约 240~330ms/请求，c≥5 约 175~190ms/请求）在两次独立测量中均出现，结论未知，登记给 4.2.4 定位，本卡不改代码、不调参。
6. 每级"样本/次 = 300"是"先到者止"的命中结果；语义单路因吞吐仅约 3.4 TPS 未打满 300 样本（baseline 30 秒内 94~101 个；c=1 复现轮为 90~108 个），样本数与 P95 一并如实列出。
7. **复算边界**：结果 JSON 的 `levels[]` 只落聚合指标，**不含原始样本数组**，故 P50/P95/P99 无法由 JSON 重算，只能复算 `summary`（中位/最差 P95、TPS 中位、错误率最大）。原始样本留存登记为跟踪项（承接 = 4.2.4 或后续压测包）。

---

## 六、未达标处置

| 项 | 处置 |
| --- | --- |
| 语义检索 10k 稳态 P95（真链 c=1 最差 652.85ms / 容器内口径断言击穿） | **按门槛判未达标**，转 **WBS-4.2.4**（目录检索性能调优）；本卡不改断言、不减轮次、不放宽 500ms |
| 初步观察（供 4.2.4 起点） | ①每次请求全量加载 1 万候选（`listListedSemanticCandidates`）并对 1 万向量做相似度排序；②单路串行反而慢于 5~50 路并发，疑似串行采样路径上的客户端/服务端缓存温升差异，需在受控条件下复测定位；③容器内口径同样超线，说明不是"真链网络"单一因素 |
| 关键词腿 | 达标，无处置；数字作为 4.2.4 对照基线 |
| **门槛⑥"`-Dctds.bench=true` 同结论可复现并产出 JSON"子项（V1.1 登记）** | **未兑现 = 如实登记缺口**：容器口径语义基准在写 JSON 之前断言击穿（实测 518ms），故本卡**无新 `w3102-*.json`**；可核证据 = surefire 报告（`target/surefire-reports/com.ctds.catalog.CatalogSemanticSearchBenchmarkIntegrationTest.txt`）+ 本报告 §4.3；补齐路径 = 4.2.4 达标后该命令自然产出 JSON，或后续包以"只测不判"模式复跑。**不得把 BUILD FAILURE 记为"跳过"**，也不得代填数字 |
| 门禁面 | 加压脚本**不入 CI/门禁**，本报告数字**只作证据**，不得回填为门禁判定项（DB-145 教训） |

---

## 七、证据路径（可复算）

| 证据 | 路径 | 关键字段 |
| --- | --- | --- |
| 关键词腿原始结果 | `build-output/w421-bench/ramp-keyword-baseline.json` | `levels[15]`（5 级 × 3 重复）、`summary[5]` |
| 语义腿原始结果 | `build-output/w421-bench/ramp-semantic-baseline.json` | `levels[15]`、`summary[5].p95WorstMs = 652.85` |
| 语义腿 c=1 复现结果 | `build-output/w421-bench/ramp-semantic-c1-confirm.json` | `summary[1].p95WorstMs = 477.53` |
| 加压执行日志 | `build-output/w421-bench/ramp-keyword-baseline.log` / `ramp-semantic-baseline.log` / `ramp-semantic-c1-confirm.log` | 逐行取样 |
| 数据集四项断言（A4 双条件） | `build-output/w421-bench/verify-20261205-194112.json`（修复批复跑）/ `verify-20261205-183236.json`（基线执行当时） | `datasets=10000 / products=10000 / keywordHit=2000 / categoryCount=24 / categorySpreadMaxDeviation=0.67 / verdict=PASS` |
| 前置检查 | `build-output/w421-bench/precheck-fix.log` | P1 分支/梢、P2 Docker 29.8.1 + 容器 Up、P3 两库行数 + Flyway 6/6 与 2/2、P8 非 bench 库连接 **0** |
| 清理守卫红相（旧脚本静默误删） | `build-output/w421-bench/w421-red-T1-replay-fix.log` | 段内 10001 → 0、非基准行 1 → 0、`OLD_SCRIPT_EXIT=0`（无守卫）；旧脚本经 `git show 7edc91d4^:scripts/benchmark/catalog-cleanup.sql` 复现 |
| 清理守卫绿相 T1 / T7 | `build-output/w421-bench/w421-green-T1-fix.log` / `w421-green-T7-orphan-fix.log` | `EXIT=3`、段内 10001 行不变、明细打印非基准行 / 孤儿产品 |
| 清理守卫绿相 T2 / T6 | `build-output/w421-bench/w421-green-T2-fix.log` / `w421-green-T6-idempotent-fix.log` | 段内 10000/10000 → 0/0、**段外 2 资源 + 1 产品不变**、`T2_EXIT=0`；空段重复 `T6_EXIT=0` |
| 白名单 / 口令通道 | `build-output/w421-bench/w421-green-T34-waivers-fix.log` | `T3_EXIT=2`（`ctds_catalog`）/ `T3b_DBHOST_EXIT=2` / `T3c_CONTAINER_EXIT=2` / `T4_EXIT=2`（缺口令） |
| 加压器护栏 | `build-output/w421-bench/ramp-guards-fix.log` | 非法路径 2 / 外部主机 2 / 不可达 3 |
| 容器内口径关键词 | `services/catalog-service/target/benchmark/w337-bench-20261205-184942.json`（gitignored） | `threshold.verdict=PASS`，五场景 P95 = 64/37/51/40/53ms |
| 容器内口径语义（失败，**实测 518ms**） | `services/catalog-service/target/surefire-reports/com.ctds.catalog.CatalogSemanticSearchBenchmarkIntegrationTest.txt`（+ `.xml`） | `Tests run: 1, Failures: 1`、`Expecting 518L ≤ 500L`、110.1s；**无 JSON 产物**（失败在写盘前） |

> 上述 `build-output/` 与 `target/` 均受 gitignore（不入库）；本报告只列**实际存在**的路径（编码段原 `precheck.log` / `w421-red-T2345.log` / `container-semantic-bench.log` 等未留存，已从本表删除，不留幽灵证据）。复算方式见执行手册第 5~6 步与 §6.1。
