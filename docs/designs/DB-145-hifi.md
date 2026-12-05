# DB-145 高保真设计（编码契约，V1.0，2026-12-05）

> 任务卡：`docs/tasks/DB-145-语义检索基准移出常态面-2026-12-05.md`｜方向：`DB-145-lofi.md` V1.0｜裁定：方案①（编排师 2026-12-05「全部按建议」）
> 生效条件：本文件即编码契约（与裁定同源；≤1 天卡按 AGENTS §4 两级一并提交）。

## 1. 行为契约（可验证）

| # | 契约 | 验证方式 |
| --- | --- | --- |
| B1 | 默认执行 `mvn … test`（不带任何开关）时，`CatalogSemanticSearchBenchmarkIntegrationTest` **不执行**（记为 skipped，退出码 0） | 目标类单跑：`Tests run: 1, Skipped: 1` |
| B2 | 显式 `-Dctds.bench=true` 时，该类**真实执行**且原有断言全部生效 | 目标类单跑：`Tests run: 1, Skipped: 0`，产出 `target/benchmark/*.json` |
| B3 | 断言强度不变：`P95_BUDGET_MS = 500L` / `ROWS_10K = 10000` / `ROUNDS_10K = 50` / 断言正文零改动 | 源码逐字核对 + S21 三条常量断言 |
| B4 | 每轮门禁报告出现 `| benchmark | PENDING | PENDING-MANUAL tool=mvn |`，且不影响 GREEN | S21 fixture 运行断言 |
| B5 | 配置文件删除 `stages.benchmark` 时，门禁 fail-closed（`config.stages.benchmark ERROR` + 退出码 2） | runner 已知阶段清单校验 |
| B6 | 判定阈值 / 其余阶段启停 / 扫描面 / 排除项 / 五态与退出码语义零变更 | diff 锚定（config 仅新增段 + 三处 note + changeLog/version） |

## 2. 文件级改动（精确）

| 文件 | 改动 |
| --- | --- |
| `services/catalog-service/src/test/java/com/ctds/catalog/CatalogSemanticSearchBenchmarkIntegrationTest.java` | +1 import（`org.junit.jupiter.api.condition.EnabledIfSystemProperty`）；类级注解 `@EnabledIfSystemProperty(named = "ctds.bench", matches = "true")`；类注释补裁定/手动命令/强度不变说明。**方法体与常量零改动** |
| `scripts/gates/gates-config.json` | V1.15→V1.16：新增 `stages.benchmark`；`unitTest.note`/`coverage.note` 补 V1.16 句；`gateSelfTest.note` 更新为二十三场景 213 断言 + 112s；`changeLog` 追加 V1.16；`version` |
| `scripts/gates/run-gates.ps1` | `$knownStageNames` 19→20（插入 `benchmark`，位于 `unitTest` 之后）；B4 注释由"19 段齐全"改"20 段齐全、6 个关闭段"；新增 DB-145 record 注释 |
| `scripts/gates/selftest.ps1` | 头注加 S21 说明；S20 之后新增 S21 场景（12 断言） |
| `scripts/gates/README.md` | 检查项表新增 `benchmark` 行；场景表补 S20/S21；`gateSelfTest` 行计数 201→213、时长数据点；变更留痕新增 DB-145 V1.16 条；哈希基线链补 V1.15/V1.16 |
| `docs/adr/ADR-018-质量度量门禁接入.md` | 修订记录新增 V1.14 条（背景/决策/理由/备选/业务影响/影响范围/可替换性/残余风险/验证 + 新哈希） |
| `docs/manuals/C-11.2-语义检索-验收剧本.md` | S4 命令补 `-Dctds.bench=true` + 一句说明（**业务判定零变更**） |
| 台账 / 任务卡 / 设计 / 日志 | DB-145 行、DB-146~150、§三、§四、§二总账重算；本卡执行记录；开发日志 |

**零改动面（自证）**：产品源码（`src/main`）、pom、依赖、数据库、前端、其他 11 份剧本。

## 3. 门禁语义设计

| 键 | 值 | 语义 |
| --- | --- | --- |
| `stages.benchmark.enabled` | `false` | 运行器不执行该段 |
| `stages.benchmark.status` | `PENDING-MANUAL` | 手动基准、非判定面；匹配 `PENDING*` → 每轮报告出 PENDING 行（不触发 `.disabled` 告警，也不阻断 GREEN） |
| `stages.benchmark.tool` | `mvn` | 报告行可见 `tool=mvn`（表明执行载体是 Maven 手动命令，而不是"无主的空段"） |
| `stages.benchmark.note` | 完整命令 + 背景 + 承接 | 唯一正确的运行入口，避免口口相传漂移 |

- 运行器 `knownStageNames` 增加 `benchmark`：**删段即红（exit 2）**，防止"把可见行也一起删掉"。
- PENDING 循环遍历全部 stage，无需为 benchmark 写执行器（当前无执行器是**有意**的：翻 `enabled=true` 会变成名义启用，note 已写明禁止）。

## 4. selftest S21 断言表（12 条，只增不减）

| # | 断言 |
| --- | --- |
| 1 | 真实配置存在 `stages.benchmark` |
| 2 | `enabled == false` |
| 3 | `status == PENDING-MANUAL` |
| 4 | `stages.unitTest.goals` 不含 `ctds.bench`（不夹带开关） |
| 5 | 基准源码存在于规范路径 |
| 6 | 源码含 `@EnabledIfSystemProperty(named = "ctds.bench", matches = "true")` |
| 7 | 源码含 `P95_BUDGET_MS = 500L` |
| 8 | 源码含 `ROWS_10K = 10000` |
| 9 | 源码含 `ROUNDS_10K = 50` |
| 10 | fixture 门禁退出码 0 |
| 11 | 报告含 `| benchmark | PENDING | PENDING-MANUAL` |
| 12 | 报告结论 `-> GREEN` |

**红相锚**：首跑（源码路径少剥一层）5 条失败 → 修正后 213 断言 0 失败；若未来删注解 / 放宽阈值 / 删登记，对应断言必红。

## 5. 边界值与异常行为

| 场景 | 期望 |
| --- | --- |
| 无 Docker | 该类仍 skipped（`@Testcontainers(disabledWithoutDocker=true)` 在前，开关在后，两者都为"不跑"） |
| 传 `-Dctds.bench=false` / 不传 | skipped（`matches="true"` 严格等值） |
| 传 `-Dctds.bench=true` 但无 Docker | skipped（容器不可用，不误判为通过） |
| 开关下发起基准且慢态越界 | 该类 **FAIL**（断言原样保留）——手动跑分仍会诚实报红，只是不再拖累总检 |
| 配置缺 `stages.benchmark` | `config.stages.benchmark ERROR` + 退出码 2 |
| 报告 PENDING 行 | 不影响 GREEN；不计入 FAIL |

## 6. 回退方案

1. 删除类注解 → 基准回到常态面（需同步删 `stages.benchmark` 与 S21，并重走门禁变更流程）；
2. 只回退配置 → 删 `stages.benchmark` 段（但 S21 与 runner 清单会红，属**故意**的强一致设计，须同批回退）；
3. 手动跑分永远可用，不依赖门禁配置。

## 7. 验证计划（对应任务卡 §七）

1. 默认面 `Skipped: 1`；2. 开关面 `Skipped: 0` + JSON 落盘；3. checkstyle 0；4. selftest 213/0；5. 全仓门禁 GREEN 且报告含 PENDING 行 + `ConfigSha256` 一致；6. 台账/剧本/日志回填。
