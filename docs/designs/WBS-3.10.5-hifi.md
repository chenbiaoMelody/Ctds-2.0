# WBS-3.10.5 高保真设计（hifi）：AI 调用日志落库

> 任务卡 `docs/tasks/WBS-3.10.5-AI调用日志落库-2026-11-29.md`；方向确认见 `docs/designs/WBS-3.10.5-lofi.md`。本稿经编排师定稿确认即为编码契约——实现与本稿不一致 = 打回项。规格 = `docs/specs/C-11.5A-AI调用日志落库.md` V1.0。

## 1. 落位总表

| # | 落点 | 动作 | 依据 |
| --- | --- | --- | --- |
| 1 | `services/evidence-service/src/main/resources/db/migration/V7__enable_ai_call_log.sql` | 新建（§2 定稿） | 规格 B1 |
| 2 | `deploy/sql/ai-call-log.sql` | 仅头注释状态行改写（§2.2 定稿），结构行零改动 | 规格 B1-4 |
| 3 | `services/evidence-service/src/main/java/com/ctds/evidence/infrastructure/JdbcAiCallLogRecorder.java` | 新建（§3 契约） | 规格 B2 |
| 4 | `services/evidence-service/src/main/java/com/ctds/evidence/infrastructure/AiCallLogProperties.java` | 新建（§5） | 规格 B3 |
| 5 | `services/evidence-service/src/main/resources/application.yml` | `ctds:` 块新增 `ai.call.log` 键（§5） | 规格 B3 |
| 6 | `common/guardrail/.../AiCallLogDdlReserveTest.java` | T1 状态标记翻转 + T2"零迁移"翻转（§6 定稿），T3 列宽 / T4 条款锁定不动 | 规格 B1-3 |
| 7 | `services/evidence-service/src/test/java/com/ctds/evidence/JdbcAiCallLogRecorderTest.java` | 新建单测（§6.3） | 规格 B2/B3 |
| 8 | `services/evidence-service/src/test/java/com/ctds/evidence/AiCallLogMigrationStructureIntegrationTest.java` | 新建 IT（§6.4） | 规格 B1 |
| 9 | `docs/adr/ADR-005-API规范与网关.md` + 台账 + `docs/manuals/C-11.5-护栏与AI审计预留-验收剧本.md` | 文书回填（§7） | 卡 §二-6 |

**pom 唯一依赖变更**：evidence-service `<dependencies>` 新增 reactor 内既有构件 `common-guardrail`（版本随 parent 2.0.0-SNAPSHOT；非外部新依赖，ADR-001 冻结面不触及）。

## 2. V7 迁移与预留文件状态行定稿

### 2.1 `V7__enable_ai_call_log.sql`

- `CREATE TABLE` 块 = `deploy/sql/ai-call-log.sql` 定稿结构**逐字拷贝**（14 列 / 2 索引 / 表注释 `AI 调用审计日志（V1.5 启用）` 原样）；
- 头注释定稿：

```sql
-- =============================================================================
-- AI 调用日志表启用迁移（WBS-3.10.5 / 规格 C-11.5A；编排师 2026-11-29 立项裁定 Q1~Q4 均 A）
-- 结构 = deploy/sql/ai-call-log.sql 定稿逐字拷贝（14 列 + 2 索引，零结构变更，列宽契约锁定于
-- common/guardrail AiCallLogDdlReserveTest）；本迁移为全仓唯一 ai_call_log 建表入口。
-- 隐私口径：仅元数据，禁止 prompt / 响应原文 / 密钥 / 个人信息（数据分级 CAT-01 / L2）。
-- 六项义务见 common/guardrail AiCallLogRecorder Javadoc（hifi §9 E-03 / DB-137）。
-- =============================================================================
```

### 2.2 `deploy/sql/ai-call-log.sql` 状态行改写（第 3 行）

原：`-- 状态：仅表结构预留。禁止在 V1.0 建表或写入；V1.5 由 C-8.4 / C-11.5 填充归属服务与 Flyway 实施。`
改：`-- 状态（2026-11-29 WBS-3.10.5 更新）：已启用——由 evidence-service V7 迁移承载（唯一建表入口，规格 C-11.5A）。历史 V1.0 口径：仅表结构预留。禁止在 V1.0 建表或写入；V1.5 由 C-8.4 / C-11.5 填充归属服务与 Flyway 实施。`

（历史三短语逐字保留 → 既有 T1 结构与历史断言面最小扰动；新状态短语 = §6 T1 新标记。）

## 3. 落库写入器契约（Q3-A）

```java
@Repository
public class JdbcAiCallLogRecorder implements AiCallLogRecorder
```

- 依赖注入：`JdbcTemplate`、`AiCallLogProperties`、`MeterRegistry`（evidence-service 既有三 Bean 面，零新增框架）；
- `record(AiCallLog log)` 流程：`enabled=false` 直接返回（等效 NOOP）→ §4 校验 → 任一违规：`discarded` 计数 + WARN（含违规列名与原因类别，不含字段值）后返回 → 通过则参数化 INSERT → `written` 计数；`DataAccessException` 等运行时异常：`failed` 计数 + WARN（异常类名 + traceId），**绝不向上抛出**（铁律：不改变调用结果）；
- SQL 常量（唯一写语句，12 参数全占位符）：

```sql
INSERT INTO ai_call_log (trace_id, feature, actor, provider, model, prompt_tokens,
    completion_tokens, latency_ms, outcome, error_code, guardrail_verdict, guardrail_reason)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
```

- `created_at` 由列默认值承载；`outcome` / `guardrail_verdict` 写枚举 `.name()`（契约枚举天然保证值域）；`error_code` 可空直传；`guardrail_reason` 沿契约归一值（"-"）直传；
- 线程安全：`JdbcTemplate` / Micrometer `Counter` 均线程安全，类无共享可变状态（契约条款要求自证）。

## 4. 校验与边界值（Q1-A：统一拒写 + 丢弃计数）

| 字段 | 上限 | 形状规则 | 违规处置 |
| --- | --- | --- | --- |
| traceId | ≤64 | 非空（构造期已归一 "-"） | 拒写 + discarded |
| feature / actor / provider | ≤64 | 非空 | 同上 |
| model | ≤128 | 非空 | 同上 |
| errorCode | ≤16 | 可空；非空仅限宽 | 同上 |
| guardrailReason | ≤64 | **仅代码形状** `^[A-Z0-9_-]{1,64}$`（含 "-" 缺省与 `GUARDRAIL_DENIED` / `1008C0015` 形态） | 同上（义务②） |

- 校验先于任何 SQL 执行；校验逻辑抽包内可见静态方法（单测直测，无需 DB）；
- actor 口径 = 主体编号（义务⑥/Q2 立项裁定）：写侧仅保证 ≤64 与非空，语义责任在调用方（契约 Javadoc 已锁定）；身份头原文如传入将按超限拒写计数——这正是预期防御行为；
- 失败矩阵：校验违规 → discarded（零 SQL 执行）；SQL 异常 → failed（已执行部分无部分提交——单条 INSERT 原子）；开关关闭 → 两计数均不动、零 SQL。

## 5. 配置与计数定稿（Q2-A / Q3-A）

`application.yml` `ctds:` 块新增（沿 `ctds.evidence.chain` env 覆盖惯例）：

```yaml
  # AI 调用审计落库（WBS-3.10.5 / 规格 C-11.5A）：默认关闭 = 安全默认（零库写入，等效 NOOP）；
  # 显式开启才写 ai_call_log。当前平台零真实 AI 调用，开启与否均无生产数据（诚实口径沿 V6 先例）。
  ai:
    call:
      log:
        enabled: ${CTDS_AI_CALL_LOG_ENABLED:false}
```

`AiCallLogProperties`：`@ConfigurationProperties(prefix = "ctds.ai.call.log")`，字段 `private boolean enabled = false;`（getter/setter 沿 `EvidenceChainProperties` 惯例）。

计数器（Micrometer，`MeterRegistry.counter(...)` 幂等获取）：

| 名称 | 含义 |
| --- | --- |
| `ctds.ai.call.log.written` | 成功写入行数 |
| `ctds.ai.call.log.discarded` | 校验拒写条数（超限/形状违规） |
| `ctds.ai.call.log.failed` | SQL 执行失败次数 |

## 6. 测试设计（Q4-A：原地翻转 + 红先行）

### 6.1 `AiCallLogDdlReserveTest` 翻转定稿（T1/T2）

- **T1**（`reservedDdlShouldMatchContract`）：结构/列集/禁列/索引/值域/禁 INSERT 断言**全部不动**；三条状态标记断言改换新口径：`sql.contains("已启用")` + `sql.contains("evidence-service V7 迁移承载")` + `sql.contains("唯一建表入口")`；历史短语（"仅表结构预留"等）保留存在性断言（§2.2 文本已含）；
- **T2**（改名 `repositoryShouldHaveSingleAiCallLogMigration`）：断言全仓 migration 目录中匹配 `ai_call_log` 的脚本**恰一条**且路径 = `services/evidence-service/src/main/resources/db/migration/V7__enable_ai_call_log.sql`；**新增结构逐字锁定**：读 V7 文件复用 `parseColumns` / `parseVarcharWidths` 解析，与 deploy DDL 解析结果相等断言（列序 + 宽度映射 + `CREATE TABLE IF NOT EXISTS ai_call_log` + 两 KEY 行）；
- 类注释与方法 `@DisplayName` 补翻转留痕：`// 历史口径（V1.0，规格 C-11.5）：零迁移；2026-11-29 随规格 C-11.5A B1-3 翻转为"V7 唯一入口"（翻转属规格变更明示结果，非测试弱化）`。

### 6.2 红相规划（测试先行）

先落 §6.1 翻转 + §6.3 单测 + §6.4 IT → 红：T1（状态行未改）红、T2（V7 不存在）红、单测编译缺失红、IT 编译缺失红 → 实现（§1 落位 1~5）→ 绿。红相清单留痕开发日志（沿 DB-135/137 惯例）。

### 6.3 单测 `JdbcAiCallLogRecorderTest`（Mockito 模拟 JdbcTemplate，离线）

映射规格 G/W/T：①默认关闭零 SQL 零计数；②显式开启合法记录 → 12 参数逐项断言（含枚举名、可空 errorCode、guardrail_reason 归一值）+ written=1；③逐列超限矩阵（64/64/64/64/128/16/64 各边界 +1 字符）→ 零 SQL + discarded=1（义务①）；④guardrailReason 形状违规（小写/空格/中文/超长）→ 拒写（义务②）；⑤traceId 65 字符拒写（义务③）；⑥SQL 抛 RuntimeException → 不抛出 + failed=1（义务④⑤，铁律）；⑦计数器名与三计数互斥断言（义务⑤）。

### 6.4 IT `AiCallLogMigrationStructureIntegrationTest`（真实 MySQL，沿 `AiConfigMigrationStructureIntegrationTest` 范式）

`@ActiveProfiles("mysql")` + `@Testcontainers(disabledWithoutDocker = true)` + `SharedMySqlContainer.register(registry, "ctds_evidence_aicalllog_it")`（新库名，沿逐类建库防 flyway_schema_history 冲突惯例）；类级 `properties = {"ctds.ai.call.log.enabled=true"}`；用例：①V1~V7 全链应用后 `ai_call_log` 存在；②`information_schema.columns` 14 列名序逐字对齐定稿清单（零内容列）；③两索引存在；④写入冒烟：注入 Bean 实插一行 → 表内恰 1 行、字段回读一致。默认关闭态零 SQL 由单测①承载；关闭态 Bean 装配正确性由既有 evidence IT 上下文（默认配置启动）隐含覆盖。

## 7. 文书回填（随实施 PR 提交）

| 文书 | 动作 |
| --- | --- |
| `docs/adr/ADR-005-API规范与网关.md` | §3-7 补记末尾追加一行：**补记（2026-11-29，随 WBS-3.10.5）**：actor 对齐决议裁定为**维持 VARCHAR(64) 不扩列、不建映射表**（主体编号口径远短于 64；身份头原文溯源如需另走变更流程扩列）。依据：任务卡 §三 Q2、台账裁决记录 |
| 台账 `docs/status/进度看板与债务登记簿.md` | 裁决记录新增行（立项裁定 Q1~Q4 均 A）；L1-3 计数随验收收口段 +1（73→74 包口径，届时按看板实况核对） |
| `docs/manuals/C-11.5-护栏与AI审计预留-验收剧本.md` | S3 T10"零迁移"语义行更新 + 对照节 WBS-3.10.5 注记（沿 DB-137 先例：业务判定字面零改动、版本不变），请 PO 审批 |
| 交付说明 | 含"能力就绪 ≠ 已产生数据"诚实口径 + pom 依赖声明（reactor 内 `common-guardrail`） |

---

**两级设计 V1.0 已生效（2026-11-29 编排师一次确认，Q1~Q5 采推荐 A；编码契约即时生效）**。
