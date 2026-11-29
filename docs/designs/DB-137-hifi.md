# DB-137 高保真设计（hifi）：AI 审计字段边界与落库安全约束治理

> 任务卡 `docs/tasks/DB-137-AI审计字段边界与落库安全约束治理-2026-11-28.md`；方向确认见 `docs/designs/DB-137-lofi.md`（Q1~Q4 均采推荐 A，2026-11-28 编排师一次确认）。本稿经编排师定稿确认（2026-11-28）即为编码契约——实现与本稿不一致 = 打回项。

## 1. 契约条款文本定稿（Q1-A：`AiCallLogRecorder` 单点权威）

`common/guardrail/src/main/java/com/ctds/common/guardrail/audit/AiCallLogRecorder.java` 类 Javadoc 改为下述文本（保留既有前两行铁律描述，重组为三段；六条款编号清单为新增）：

```java
/**
 * B2 AI 调用审计记录器契约：仅元数据；实现须自行保证线程安全。
 * 实现铁律沿 ADR-005 §3-6：绝不抛错、绝不阻塞；V1.0 默认 NOOP，不落库、不写文件；
 * 异常语义以 hifi §6 / E-04 为准。
 *
 * <p>V1.5 落库实现六项义务（hifi §9 E-03 / DB-137；条款由
 * AiCallLogDdlReserveTest 锁定，删改任一条款测试转红）：
 * <ol>
 * <li>按 DDL 列宽校验/截断：trace_id / feature / actor / provider ≤64、model ≤128、
 *     error_code ≤16、guardrail_reason ≤64（deploy/sql/ai-call-log.sql）；</li>
 * <li>guardrailReason 仅代码形状：只收原因码（如 GUARDRAIL_DENIED），
 *     禁自由文本与个人信息；</li>
 * <li>traceId 复用平台 ≤64 口径（与链路追踪 ID 同源）；</li>
 * <li>参数化 SQL，禁止字符串拼接；</li>
 * <li>暴露丢弃/失败计数：超长丢弃、写库失败等场景计数可观测；</li>
 * <li>actor 语义为主体编号（非 X-Ctds-Subject 身份头原文；64↔128 对齐决议见
 *     ADR-005 §3-7 补记，V1.5 对齐）。</li>
 * </ol>
 */
```

指针落点（不重复列宽度清单，防漂移）：

| 落点 | 改动 |
| --- | --- |
| `AiCallLog.java` 类 Javadoc | 既有 E-03 句尾追加："（六项义务条款与逐列宽度清单见 `AiCallLogRecorder` 契约，DB-137）" |
| `deploy/sql/ai-call-log.sql` 文件头注释 | 隐私口径行后追加 1 行：`-- 列宽契约与 V1.5 落库六项义务见 common/guardrail AiCallLogRecorder Javadoc（hifi §9 E-03 / DB-137）。` |

## 2. 实现落位（四件交付物）

| # | 落点 | 动作 | 定稿文本/依据 |
| --- | --- | --- | --- |
| 1 | `AiCallLogRecorder.java` / `AiCallLog.java` / `ai-call-log.sql` | Javadoc/注释按 §1 定稿文本改写（零代码行为） | §1 |
| 2 | `AiCallLogDdlReserveTest.java` | 新增 2 个测试方法（§4） | §4 |
| 3 | `docs/adr/ADR-005-API规范与网关.md` | §3 第 7 项之后追加补记块（§3 定稿文本） | §3 |
| 4 | `docs/status/进度看板与债务登记簿.md` DB-137 行 + `docs/manuals/C-11.5-护栏与AI审计预留-验收剧本.md` | 承接口径更新 + 剧本注记（§5、§6） | §5/§6 |

台账 DB-137 行"承接口径"追加文本（草案，随实施微调）：

> **（2026-11-28 实施段 B案落地）V1.5 承接清单**：C-8.4 / C-11.5 落库卡立项时必须将六项义务写入其验收标准——①按 DDL 列宽校验/截断（trace_id/feature/actor/provider ≤64、model ≤128、error_code/guardrail_reason 中 error_code ≤16、guardrail_reason ≤64）；②guardrailReason 仅代码形状；③traceId ≤64 平台口径；④参数化 SQL；⑤暴露丢弃/失败计数；⑥actor=主体编号（对齐决议见 ADR-005 §3-7 补记）。权威条款文本 = `AiCallLogRecorder` Javadoc（机器锁定：`AiCallLogDdlReserveTest`）；不得弱化或遗漏，弱化 = 评审打回项。

## 3. ADR-005 §3-7 补记文本定稿（Q3-A：追加不改史）

`docs/adr/ADR-005-API规范与网关.md` §3 第 7 项（鉴权契约）末尾追加：

> **补记（2026-11-28，随 DB-137，架构变更留痕）**：AI 调用审计表 `ai_call_log.actor VARCHAR(64)` 语义裁定为**主体编号**（平台主体编号 / 内部服务标识），不承载身份上下文头 `X-Ctds-Subject` 原文（其口径 ≤128）。V1.5 落库实现写入 actor 时须取主体编号；如需身份头原文溯源，另行扩展列或建映射表，不得将 >64 字符值写入本列。`actor` 列宽 64 与身份头 128 的对齐决议（是否扩列 / 是否建映射）归 C-8.4 / C-11.5 V1.5 落库卡立项时评估。依据：`docs/designs/WBS-3.10.3-hifi.md` §9 E-03、`docs/tasks/DB-137-…-2026-11-28.md` §三（B案裁定）、台账裁决记录 2026-11-28。

## 4. 测试设计（Q2-A：`AiCallLogDdlReserveTest` 新增 2 用例）

承载类：`common/guardrail/src/test/java/com/ctds/common/guardrail/AiCallLogDdlReserveTest.java`（沿既有 T10 范式：读仓库文件 + contains/equals 断言；repoRoot 定位复用既有 `Path.of("..", "..")`）。

### 4.1 用例 A：`ddlVarcharWidthsShouldMatchContractLimits`

解析 DDL 全部 `VARCHAR(n)` 列（新增私有方法 `parseVarcharWidths`，逐行正则 `列名 + VARCHAR(数字)`，大小写不敏感，沿用 `parseColumns` 的逗号前缀/注释行跳过风格），与类内常量期望映射表逐列断言：

| 列 | 期望宽度 | E-03 对应 |
| --- | --- | --- |
| trace_id | 64 | 义务 1/3 |
| feature | 64 | 义务 1 |
| actor | 64 | 义务 1/6 |
| provider | 64 | 义务 1 |
| model | 128 | 义务 1 |
| outcome | 16 | 枚举列（同表一并锁定） |
| error_code | 16 | 义务 1 |
| guardrail_verdict | 16 | 枚举列（同表一并锁定） |
| guardrail_reason | 64 | 义务 1/2 |

"逐列"口径 = **全表 9 个 VARCHAR 列**（E-03 点名 7 列 + 同表 2 个枚举列一并纳入，锁定面最大化）。`assertEquals(期望表, 解析结果)`：改宽任一列、新增/删除 VARCHAR 列均转红。

### 4.2 用例 B：`recorderJavadocShouldCarryE03ObligationClauses`

读取 `AiCallLogRecorder.java` 源文件，断言以下 10 个稳定标记子串逐一存在（与 §1 条款文本逐字对应）：

```
"按 DDL 列宽校验/截断"   "trace_id / feature / actor / provider ≤64"
"model ≤128"            "error_code ≤16"        "guardrail_reason ≤64"
"仅代码形状"             "traceId 复用平台 ≤64 口径"
"参数化 SQL"             "丢弃/失败计数"          "主体编号"
```

删/改任一条款 → 红。`AiCallLog` 指针句不再单独测试锁定（价值低，评审核对兜底——最小面）。

### 4.3 转红反向验证法（验收标准②）

临时把 DDL `model VARCHAR(128)` 改 `VARCHAR(256)` → 用例 A 红；临时删除任一条款行 → 用例 B 红。两向验证留痕交付说明（改动即撤，不入库）。

## 5. 规格 → 设计 → 测试 → 剧本映射

| E-03 义务 | 设计落点 | 测试锁定 | 剧本/台账 |
| --- | --- | --- | --- |
| ①列宽校验/截断 | §1 条款 1 | 用例 A 全表映射 + 用例 B 宽度标记 | C-11.5 S3 注记 |
| ②reasonCode 仅代码形状 | §1 条款 2 | 用例 B"仅代码形状" | C-11.5 S3 注记 |
| ③traceId ≤64 平台口径 | §1 条款 3 | 用例 B"traceId 复用平台 ≤64 口径" | C-11.5 S3 注记 |
| ④参数化 SQL | §1 条款 4 | 用例 B"参数化 SQL" | 台账承接（V1.5 卡验收标准） |
| ⑤丢弃/失败计数 | §1 条款 5 | 用例 B"丢弃/失败计数" | 台账承接（V1.5 卡验收标准） |
| ⑥actor=主体编号 | §1 条款 6 + §3 ADR 补记 | 用例 B"主体编号" | 台账裁决记录 |

## 6. 剧本影响结论（Q4-A）

- **C-11.5 剧本需注记**：S3 行预期 "T10 2/2：DDL 14 列…" → "T10 4/4：DDL 14 列 / … / 列宽↔契约上限逐列锁定 / E-03 六项义务条款锁定"；对照节追加 DB-137 注记。命令行不变。随实施 PR 提交并提示 PO 审批。
- C-11.1 / C-11.1A / C-11.2 / C-8.x：零影响（验收对象零触碰）。

## 7. 验证命令（编码段交付口径）

1. `mvn -B -ntp -pl common/guardrail test`（含新 2 用例，模块全绿）；
2. `mvn -B -ntp checkstyle:check -pl common/guardrail`（0 违规；Javadoc 折行按 120 列内控制）；
3. 全仓门禁单发 `scripts/gates/run-gates.ps1` GREEN（coverage 不劣于基线——本卡源码零行为改动，纯注释/测试增量，预期不劣化；若遇门禁强杀先清全部 `target/jacoco.exec` 再复跑）；
4. 转红反向验证两向留痕（§4.3）。

## 8. 零改动与诚实边界

1. `AiCallLog` 构造行为、12 组件清单、归一口径、errorCode 可空——零改动；`AiCallLogContractTest` 零改动；
2. `GuardrailChain` / `GuardedModelGateway` / `AiCallOutcome` / `GuardrailVerdict`——零改动；
3. DDL 列定义（列名/宽度/索引/列级注释）——零改动，仅文件头注释 +1 行指针；
4. 无新依赖、无 Flyway 迁移、无建表、无门禁配置改动；
5. 本卡不消除任何 V1.0 线上风险（V1.0 零落库），交付的是"V1.5 实现时义务不被遗忘/弱化"的流程保障——不得宣称"AI 审计已落库/已加固"。

## 9. 勘误位与观察项

（V0.9 空；实施/评审段发现的偏差按"勘误说明 + 影响范围"追加，不改历史段落。）

- **E-01（评审① P2 处置，2026-11-28）**：§6 剧本影响结论仅 prescribe C-11.5 S3 计数，遗漏 S1（整模块跑，24→26）与 S4（全仓总数随合并漂移）。已随评审修复：S1 预期 24→26、S4 改"以当次实际输出为准"口径（原 2238 属既有剧本债一并校正）、修订注记措辞同步。影响范围：仅 C-11.5 剧本 S1/S4 预期文案与修订注记节；S1~S4 命令与通过判定阈值、§6 其余结论不变。
- **E-02（评审① P3 登记，2026-11-28）**：§1 条款块与实现 Javadoc 的折行点存在差异（拼接后逐字相同），系 checkstyle 120 列约束。**条款逐字一致性按拼接文本判定**，折行点以实现为准；§1 代码块文本保持定稿原样不改。
- **E-03（评审③ P3 登记，2026-11-28）**：§2 承接清单草案中"error_code/guardrail_reason 中…"为编辑残留冗余短语，落库台账文本已收敛（数字无漂移）；**以台账落库文本为准**。另三项措辞精度登记（评审③）：强表述（Javadoc/剧本"删改任一条款即红"）与台账"存在性下界"限定口径**可并存**（每条款 ≥1 标记，整条删除必红；残余弱化面由评审把关），后续触碰时统一为"删除任一条款或改动条款要点即红"；"交接清单/承接清单"统一用"承接清单"；"hifi §9 E-xx"双文档编号维持现状（可唯一消歧）。

## 10. 确认记录

| 版本 | 日期 | 角色 | 说明 |
| --- | --- | --- | --- |
| V0.9 | 2026-11-28 | AI | 两级一并起草（lofi Q1~Q4 均采推荐 A），待编排师一次确认 |
| V1.0 | 2026-11-28 | 编排师 | **两级一次确认（Q1~Q4 采推荐 A），定稿确认 = 编码契约生效** |
