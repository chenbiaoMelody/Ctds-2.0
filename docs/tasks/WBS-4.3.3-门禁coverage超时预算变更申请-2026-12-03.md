# WBS-4.3.3 门禁变更申请卡：coverage 段超时预算 2700 → 3600s（2026-12-03）

- 申请日期：2026-12-03
- 申请人：AI 编码会话（承接 `docs/logs/Ctds-项目开发日志-26-12-03-1552.md` 续点"门禁复跑"；复跑结论落盘于 `docs/logs/Ctds-项目开发日志-26-12-03-2227.md`）
- 关联任务：`docs/tasks/WBS-4.3.3-国密合规验证-2026-12-03.md`（L1-4 验证与证据类）
- 变更对象：`scripts/gates/gates-config.json`（`stages.coverage.timeoutSeconds` 2700→3600 + `stages.coverage.note` + `changeLog` + `version` V1.14→**V1.15**）、`docs/adr/ADR-018-质量度量门禁接入.md`（**V1.13**）、`scripts/gates/README.md`（超时预算节 + 变更留痕 + 哈希基线）
- 授权：**✅ 2026-12-03 编排师裁定 A**（会话回复"**A**" = 走 ADR-018 变更流程延长 coverage 预算；本卡 §四 A 案）
- 状态：🟢 **已落地并验证通过（2026-12-04 00:46）**——config V1.15 + ADR-018 V1.13 + README 三处同步，新基线 `ConfigSha256 6553fe1b…1923`；单发全仓门禁 **GREEN**（`gate-report-20261204-004604.md`，PASS=15 / FAIL=0，coverage overall 92.59%）；未推送

## 一、为什么提这份申请（业务可读）

门禁里有一项"代码覆盖率测量"，做法是**把全仓测试再跑一遍并统计每行代码被覆盖的比例**。它现在的时间上限是 45 分钟；2026-12-03 同一天连续两轮全仓门禁里，这项检查都在**已经跑到最后一个模块的最后几个测试类时**被强制掐断——测试本身一个失败都没有，只是时间不够。

掐断的后果很直接：整轮门禁判 RED，于是"证据包已经做完"的 4.3.3 无法进入评审与验收。如果不处理，后面每个任务包都会反复撞同一面墙（历史记录：近 12 次门禁里 5 次同类超时）。

这次申请只做一件事：**把这项检查的等待上限从 45 分钟放到 60 分钟**。它不改任何合格线——覆盖率仍要求整体 ≥70%、核心模块 ≥80%，变异杀除率仍 ≥60%，阶段范围、扫描面、报告五态与退出码语义都不动。**只延长"允许等多久"，不放宽"必须做到多好"。**

## 二、现象与证据（可复核）

| # | 证据 | 位置 |
| --- | --- | --- |
| 1 | 首跑（编码段）：coverage `timed out after 2700s`，其余 14 段 PASS，PASS=14/FAIL=1/SKIP=2/ERROR=0 | `scripts/gates/reports/gate-report-20261203-151659.md` |
| 2 | 复跑（本卡触发）：同样 coverage `timed out after 2700s`（elapsedSec **2705**），PASS=14/FAIL=1/SKIP=2/ERROR=0/PENDING=5（PENDING 全为既存 toolchain 挂起：frontendE2E / dependencyScan / duplication / complexity / moduleDependency） | `scripts/gates/reports/gate-report-20261203-221941.md`（RunLabel `20261203-210016-3098`） |
| 3 | 复跑 coverage 段内 **318 条 `Tests run: … -- in <类>` 汇总行，`Failures: 0, Errors: 0` 逐条匹配，非零行 = 0** | `%TEMP%\ctds-gate-coverage-out.log` |
| 4 | 掐断位置 = 最后一个模块 `services/evidence-service` 测试尾部（22:12:43 仍在 `EvidenceWriteIntegrationTest`，该类 6 例全绿）；`jacoco:report` 已执行至 `metering-billing` | 同上 + `scripts/gates/reports/gate-report-20261203-221941.md` |
| 5 | 同轮其余质量结论全绿：mutationTest PASS（kill rate **69.34%**，95/137）、sast PASS（0 findings）、unitTest PASS（**1414s**）、前端三段 PASS、secretsScan 3279 文件 0 命中 | 同上报告 |
| 6 | **配置零漂移**：`ConfigSha256 = e7d57b928104ad229bf72e20ad079f037cbb26116c672ea957be192aeedb87bd`，与最近 GREEN 基线（`gate-report-20261202-220009`）逐字一致 | 两份报告头部 |
| 7 | **无负载干扰**：跑门禁时演示环境未运行（8080/8083/8084/5173 均未监听、`docker ps` 空） | 日志 `-2227` §关键决策 5 |
| 8 | 历史同型：ADR-018 V1.14 changeLog 已记录 2026-12-01 13:18 轮 coverage 段在 metering-billing 处被 2700s 强杀；近 12 次门禁同类超时 5 次 | `docs/adr/ADR-018-质量度量门禁接入.md` V1.12 行 |

**定性**：门禁**执行层预算不足**（机制性），非本卡交付面缺陷（零 `src/main` 改动、零用例失败、配置哈希未漂移）。

## 三、根因

- coverage 段的命令是 `org.jacoco:jacoco-maven-plugin:0.8.12:prepare-agent test org.jacoco:jacoco-maven-plugin:0.8.12:report`，**与 unitTest 段跑的是同一套全仓测试再跑一遍**（插桩开销更高）。
- 实测：unitTest 段本轮 1414s；coverage 段带 JaCoCo agent 后 2705s 仍未跑完（约为 unitTest 的 1.9 倍）。仓库自 2026-11-11（V1.13 将 1800→2700）以来测试规模继续增长（本卡新增 11 例、WBS-3.3.7 等包亦持续加测），2700s 预算重新进入不足区间。
- 超时预算与实测时长的余量原则（V1.5→V1.7→V1.13 一脉相承）= 预算应覆盖最差观测值并留余量；当前最差观测 = **>2705s 且未完成**，故 2700s 不满足该原则。

## 四、可选项（技术方案对比）

| 选项 | 内容 | 结论 |
| --- | --- | --- |
| **A（本卡，编排师已裁定）** | `stages.coverage.timeoutSeconds` 2700 → **3600s**（60 分钟），只延长执行上限 | **采**：最小改动、可随时按同一流程再调；对最差观测值（>2705s 未完成）留约 33% 余量；不放宽任何判定阈值 |
| B | 不改配置，换空闲机器 / 低负载窗口重跑 | 弃：本机已无演示负载（证据 7），复现概率高；且属"反复重交相同内容"，违背两错即清 |
| C | 拆分/并行 coverage（分模块并行跑再聚合） | 弃（本卡范围外）：门禁结构变更、改动面大、并发下 jacoco.exec 与超时清扫互相干扰（ADR-018 V1.12 残余风险④），另立卡 |
| D | 测试提速（Spring 上下文合并 / Testcontainers 复用 / 基准类移出常态面） | 弃（本卡范围外）：长期最优但工作量大，登记后续候选 |

## 五、落地键位与代码改动（编码契约）

1. `scripts/gates/gates-config.json`
   - `stages.coverage.timeoutSeconds`: `2700` → `3600`（**唯一阈值类改动**）；
   - `stages.coverage.note`：前缀追加 V1.15 条目（背景 / 依据 / 强度零变化）；
   - `changeLog`：前缀追加 V1.15 条目（授权原话与留痕载体清单）；
   - `version`: `V1.14` → `V1.15`。
2. `docs/adr/ADR-018-质量度量门禁接入.md`：修订记录追加 **V1.13** 条目（背景 / 决策 / 理由 / 备选 / 业务影响 / 影响范围 / 可替换性 / 残余风险 / 验证），并登记新 `ConfigSha256`（外部登记，changeLog 不内嵌当前哈希）。
3. `scripts/gates/README.md`：超时预算表述 `coverage 2700 秒〔V1.13〕` → `3600 秒〔V1.15〕`；变更留痕补 V1.15；哈希基线更新。
4. `scripts/gates/selftest.ps1`：**零改动**——已核对selftest 不依赖真实配置的 coverage 超时字面值（S11/S14/S15/S17/S18/S20 均使用 fixture 内自设 `timeoutSeconds=2`），断言 201 条不受影响。
5. `scripts/gates/run-gates.ps1`：**零改动**（超时读取自 config，逻辑不变）。

## 六、强度申辩与禁止项

- **强度只增不减**：判定阈值（core 80 / overall 70 / mutation 60）零改动；阶段启停范围零改动；扫描面零改动；报告五态与退出码语义零改动；PASS/FAIL 行格式零改动。改动后最坏单轮门禁耗时增加 ≤15 分钟（仅当 coverage 真的慢到需要时才发生）。
- **禁止项**：不改任何阈值；不新增/关闭阶段；不以 SKIP 冒充 PASS；不因超时推断 GREEN；不为"跑绿"删减测试或用例；不引入新依赖。
- **可替换性**：反向改回 `2700` + 同步 note/changeLog/version 即回退；ADR 版本条目保留历史不删。

## 七、关闭条件映射

| # | 关闭条件 | 状态 |
| --- | --- | --- |
| 1 | 编排师授权走变更流程 | ✅ 2026-12-03 回复"A" |
| 2 | 本申请卡落盘（证据 + 方案对比 + 强度申辩） | ✅ 本文件 |
| 3 | `gates-config.json` V1.15 落地（timeoutSeconds + note + changeLog + version） | ✅ 2026-12-04 00:1x（`coverage.timeoutSeconds=3600`，JSON 解析校验通过） |
| 4 | ADR-018 V1.13 + README 同步 + 新 `ConfigSha256` 外部登记 | ✅ `6553fe1b…1923`（ADR-018 V1.13 / README 留痕 + 超时预算节 / 本卡 / 任务卡 / 日志） |
| 5 | 单发全仓门禁复跑 **GREEN**（`ConfigSha256` 与本次登记值逐字一致、coverage ≥ 最近基线） | ✅ `gate-report-20261204-004604.md`（RunLabel `20261203-231124-5139`，ExitCode 0，PASS=15 / FAIL=0 / SKIP=2 / ERROR=0 / PENDING=5；`ConfigSha256` 逐字一致；coverage overall **92.59%** = 最近基线同值，core auth 90.77 / crypto 89.74 / did 96.16 / metering-billing 95.18） |
| 6 | 任务卡 §五 + 开发日志回填（含业务可读说明） | ✅ 任务卡 §五/§七 + 日志 `docs/logs/Ctds-项目开发日志-26-12-04-0049.md`（评审修复批更正：原引 `-0055` 系笔误，该文件不存在） |

## 八、执行记录

### 8.1 落地段（2026-12-03）

- 冷启动复述 → 编排师裁定 A → 本申请卡落盘 → 配置/ADR/README 三处同步 → 记录新 `ConfigSha256` → 单发复跑 → 回填。
- 落地明细：① `gates-config.json`：`version` V1.14→V1.15；`stages.coverage.timeoutSeconds` 2700→**3600**；`stages.coverage.note` 前缀 V1.15 条目（背景 + 依据 + 阈值零变化 + 申请卡路径）；`changeLog` 前缀 V1.15 条目（授权原话 + 证据 + 强度申辩 + 哈希外部登记声明 + version 变更）。② ADR-018：修订记录新增 **V1.13** 条目（背景 / 决策 / 理由 / 备选 / 业务影响 / 影响范围 / 可替换性 / 残余风险 / 验证 + 基线链 `adc3f98b…5cfb`→`e7d57b92…87bd`→`6553fe1b…1923`）。③ README：检查项节版本行 V1.14→V1.15、超时预算节 `coverage 3600 秒〔V1.15；V1.13 起 2700 秒〕`、变更留痕新增 V1.15 条目。④ 零改动确认：`run-gates.ps1`（超时自 config 读取）、`selftest.ps1`（不依赖真实 coverage 超时字面值，201 断言不变）。
- 验证：selftest 单跑 **201 断言 0 失败**（108s，日志 `build-output/w433-v115-selftest.log`）；单发全仓门禁 **GREEN**——`gate-report-20261204-004604.md`（RunLabel `20261203-231124-5139`，2026-12-03 23:11:24 → 2026-12-04 00:46:05，**5681s**，ExitCode 0，PASS=15 / FAIL=0 / SKIP=2 / ERROR=0 / PENDING=5）；coverage PASS overall **92.59%（16850/18198）**、core [auth 90.77% / crypto 89.74% / did 96.16% / metering-billing 95.18%]，段内实测约 **2770s**（末模块 jacoco 报告 00:39:30；旧 2700s 上限差约 70s 即超 = 与超时归因自洽，3600s 留约 23% 余量〔分母 = 3600s 预算；等价表述 = 对最差观测 2705s 留约 33% 余量，见 ADR-018/README/config.note 口径〕）；unitTest PASS 2022s / mutationTest PASS 69.34%（95/137）/ sast PASS 0 findings / 前端三段 PASS / secretsScan 3279 文件 0 命中 / gateSelfTest 201 断言 101s；`ConfigSha256 6553fe1b…1923` **逐字一致**。
- 后续：本变更卡关闭（六条关闭条件全部达成）；4.3.3 任务卡回到主流程 **4 视角评审**；推送 origin 待编排师指示。
