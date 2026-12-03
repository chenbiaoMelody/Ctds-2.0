# DB-144 门禁变更申请卡：coverage 段残留 `jacoco.exec` 致下一轮确定性 RED（2026-12-02）

- 申请日期：2026-12-02
- 申请人：AI 编码会话（冷启动承接 `docs/logs/Ctds-项目开发日志-26-12-02-1427.md` 续点 A）
- 关联债务：台账 `docs/status/进度看板与债务登记簿.md` DB-144 行（S3，2026-12-01 登记）
- 变更对象：`scripts/gates/run-gates.ps1`（coverage 段前置清理）、`scripts/gates/selftest.ps1`（新增 S20 探针）、`scripts/gates/gates-config.json`（V1.14 登记）、`scripts/gates/README.md`、`docs/adr/ADR-018-质量度量门禁接入.md`（V1.12）
- 授权：**✅ 2026-12-02 编排师授权走门禁变更流程**（原话"3、授权走变更流程"；台账 DB-144 行 / 日志 `-1427` 留痕）
- 状态：🟢 **已关闭并合并（2026-12-02 关闭 / 2026-12-03 合并）**——四条关闭条件全部达成，全仓门禁 GREEN（`gate-report-20261202-220009.md`）；分支 `feat/DB-144-门禁coverage残留exec` 已推送并建 **PR #64**（2026-12-02），PR 门禁三轮 GREEN（见 §8.3）；**编排师"评审确认；授权合并"→ PR #64 MERGED（merge commit `044f4ef1`，2026-12-03）**

## 一、为什么提这份申请（业务可读）

门禁（项目的自动质量检查）存在一个"**上一轮跑崩了，下一轮就必红**"的毛病：检查项太多、跑得久，某一轮在"覆盖率测量"环节被时限掐断后，会在构建目录里留下半截数据文件；下一轮即使代码一行没改、测试全部通过，也会因为这个半截文件被判"覆盖率检查失败"。

这不是代码缺陷，也不是配置漂移，而是**检查工具自己的清理不到位**。它会让"红灯"失去可信度：真正的问题和上一轮的残留混在一起，需要人工逐个排查才能确认。

## 二、现象与证据（可复核）

| 证据 | 内容 |
| --- | --- |
| `scripts/gates/reports/gate-report-20261201-213657.md` | 2026-12-01 晚间全仓门禁：PASS=14 / **FAIL=1（coverage）**，其余全绿，`ConfigSha256` 与基线逐字一致（非配置漂移） |
| `%TEMP%\ctds-gate-coverage-out.log` | jacoco 报 `Unknown block type 0`，reactor 24/25，evidence SKIPPED |
| `build-output/evidence/jacoco-corrupt-metering-20261201.exec`（gitignored，751,610 B） | 故障现场：2026-12-01 13:18 轮在 metering-billing 处被 2700s 超时强杀留下的**截断** exec |
| `build-output/mbb-coverage-repro.out.log`（gitignored） | 清理该模块 `target/jacoco.exec` 后，同模块 `mvn prepare-agent test report` → **73/73 + BUILD SUCCESS**（反证：唯一变量就是这个文件） |
| 台账 DB-144 行 | 根因、处置、证据、授权与关闭条件登记 |

## 三、根因

1. coverage 段的命令形态是 `org.jacoco:jacoco-maven-plugin:0.8.12:prepare-agent test ...:report`（ADR-018 决策①，零 pom 变更）；
2. JaCoCo agent 默认以 **append** 方式写各模块 `target/jacoco.exec`——它假设该文件总是自己上一段完整写入的产物；
3. coverage 段被超时强杀时，agent 来不及收尾，留下**截断的二进制**；下一轮 `jacoco:report` 解析该文件即报 `Unknown block type 0`，该模块 coverage 确定性 FAIL，且报错文本不指向根因；
4. 属"超时清理残留物家族"（与 DB-45 同源，但 DB-45 清的是脱缰进程，本卡清的是脱缰**产物**）。非代码缺陷、非配置漂移。

## 四、可选项（技术方案对比，本会话按授权在链路内选定）

| 方案 | 做法 | 优点 | 风险/成本 | 结论 |
| --- | --- | --- | --- | --- |
| **A 段首前置删除（选定）** | coverage 段启动前删除各模块 `target/jacoco.exec`（构建产物），每轮从白纸开始 | 最小改动；零 pom 变更；零新增 JaCoCo 参数；单轮内 surefire 多 fork 的 append 语义保持不变（不设 `jacoco.append=false`，避免多 fork 互相覆盖导致覆盖率假降）；清理范围与报告解析 glob 同构 | 若删除失败（文件被残留进程占用）本轮仍可能 RED——失败仅记录并在 FAIL 明细可见，不掩盖 | ✅ 采用 |
| B 按 RunLabel 独立 destfile | 追加 `-Djacoco.destFile=<RunLabel>.exec` + `-Djacoco.dataFile=` 同路径 | 每轮物理隔离，最彻底 | 各模块共享同一全局 exec（`jacoco.destFile` 是全局属性无法按模块区分），report 阶段要读全量数据；属性名与插件版本耦合；改动面与实测成本大，违反最小实现 | 登记为后续可选演进，不在本卡 |
| C 不改，仅登记 | 保持现状 | 零改动 | 已实证"上一轮超时 → 下一轮确定性 RED"，门禁可信性受损 | ❌ 与 DB-144 目的相悖 |

**选定 A 案**：只清理构建产物（不入库），不碰判定阈值、阶段范围、扫描面、五态与退出码语义。

## 五、落地键位与代码改动（编码契约）

1. **`scripts/gates/run-gates.ps1`**：coverage 段在启动 `mvn` 之前，按 `common\*\target\jacoco.exec` / `services\*\target\jacoco.exec` / `std-adapter\target\jacoco.exec` 删除存量 exec（best-effort；删除异常在 FAIL 明细中附加，不静默吞掉）；文件头 record 追加 DB-144 条目。
2. **`scripts/gates/selftest.ps1`**：新增 **S20** 探针（关闭条件②）——
   - fixture 放一个截断 exec（8 字节 `0x00`，等同等价故障样本）；
   - stub `mvn.cmd` 在"exec 仍存在"时 `exit /b 4`，证明清理必须先于 mvn 启动；
   - 高覆盖 `jacoco.xml`（900/1000 = 90% ≥ 70%）让阈值分支可达；
   - 断言：exit 0 + `coverage | PASS` + `overall line 90%` + 无 `mvn coverage exit 4` + 运行后 fixture 内 exec 已不存在；
   - 场景计数与断言数只增不减，头注同步。
3. **`scripts/gates/gates-config.json`**：`version` V1.13→**V1.14**；`changeLog` 新增条目；`stages.coverage.note` 追加本口径。**阈值键 / 阶段范围 / 扫描面 / `coreModules` / `secretsExcludePaths` 零改动**。
4. **`scripts/gates/README.md`**：coverage 检查项行补前置清理口径；场景表补 S20；断言计数与 `ConfigSha256` 新基线同步；变更留痕节新增 V1.14 条目。
5. **`docs/adr/ADR-018-质量度量门禁接入.md`**：修订记录新增 **V1.12**（背景/决策/理由/备选/业务影响说明/影响范围/可替换性/残余风险/验证/依据）。
6. **台账与日志**：DB-144 行回填、开发日志落盘。

## 六、强度申辩与禁止项

- **只增不减**：判定阈值（core 80 / overall 70 / 变异 60）、阶段范围、扫描面、`coreModules`、排除项、报告五态与退出码语义、PASS/FAIL 行既有格式**零改动**；新增探针 → 自动化强度只增。
- **不降低门槛**：本卡不延长超时、不放宽任何阈值、不关闭任何阶段；超时仍为 FAIL。
- **禁止项**：不改 pom、不引入依赖、不改 workflow、不改业务代码、不删除任何入库文件；`target/jacoco.exec` 为构建产物（gitignored），删除不涉及版本内容。
- **免设计声明**：本卡为 S3 级门禁执行器缺陷修复，按 AGENTS §4 免设计条款，以本变更申请卡（§三 根因 + §四 方案对比 + §五 编码契约）作为设计契约，不另出 `docs/designs/`。

## 七、关闭条件映射（台账 DB-144 四条）

| # | 关闭条件 | 本卡落地 | 状态 |
| --- | --- | --- | --- |
| ① | coverage 段启动前清理或隔离 exec（不再 append 陈旧数据） | §五-1 段首前置删除 | ✅ |
| ② | selftest 增补「截断 exec 不导致下一轮 RED」探针 | §五-2 S20 探针（红相 5 断言失败 → 绿相 201 断言 0 失败） | ✅ |
| ③ | config + selftest + README + ADR-018 留痕 | §五-3/4/5 + `ConfigSha256` 新基线 `e7d57b92…87bd` 外部登记 | ✅ |
| ④ | 全仓门禁 GREEN | `gate-report-20261202-220009.md`（PASS=15 / FAIL=0，`ConfigSha256` 逐字一致） | ✅ |

## 八、执行记录

### 8.1 编码段（2026-12-02，分支 `feat/DB-144-门禁coverage残留exec`）

- **改动文件**：
  1. `scripts/gates/run-gates.ps1`：文件头 record 追加 DB-144 条目（+10 行）；coverage 段在 `$covDefer` 之后、`mvn` 启动之前新增前置清理块（+13 行：三个 glob 枚举 + `Remove-Item -LiteralPath -Force`，best-effort）；FAIL 分支附加「pre-clean failed」明细（+2 行）。
  2. `scripts/gates/selftest.ps1`：头注新增 S20 说明（+8 行）；S19 之后新增 S20 场景（+51 行）。
  3. `scripts/gates/gates-config.json`：`version` V1.13→V1.14、`changeLog` 新增 V1.14 条目、`stages.coverage.note` 追加 DB-144 口径（其余键零改动）。
  4. `scripts/gates/README.md`：基线链、V1.14 留痕条目、当前版本、gateSelfTest 场景/断言/耗时、coverage 检查项、工具链节。
  5. `docs/adr/ADR-018-质量度量门禁接入.md`：修订记录 V1.12。
- **红相（探针先于修复）**：未改 `run-gates.ps1` 时跑 selftest 全量 → `SELFTEST FAIL - 201 assertion(s), 5 failure(s)`，**失败仅 S20 五条**（exit 0、coverage PASS、`overall line 90%`、无 `mvn coverage exit 4`、exec 已删除），其余 196 断言全绿；证据 `build-output/db144-red-s20.log`（exit 1，耗时 361s）。
- **绿相（修复后）**：`SELFTEST PASS - 201 assertion(s), 0 failure(s)`；证据 `build-output/db144-green-s20.log`（exit 0，耗时 357s）。
- **耗时说明（如实）**：两轮 selftest 均在 11 个演示服务运行期间执行（357~361s，显著高于历史 106s）；跑全仓门禁前已按既有运维惯例停服务（`all 8080-8090 stopped`，Docker 三容器保留），门禁内 gateSelfTest 实测耗时见 §8.2。README 已登记「该段时长对机器负载敏感、跑门禁前停演示服务」。
- **语法检查**：`powershell` 与 `pwsh` 双解释器 `Parser::ParseFile` → 0 错误（run-gates.ps1 / selftest.ps1）。
- **ConfigSha256 新基线**：`adc3f98b…5cfb`（V1.13）→ **`e7d57b92…87bd`**（V1.14，完整值 `e7d57b928104ad229bf72e20ad079f037cbb26116c672ea957be192aeedb87bd`）。
- **零判定改动自证**：与 `main` 版 `gates-config.json` 逐键比对，删除三个登记字段（`version` / `changeLog` / `stages.coverage.note`）后 JSON 序列化**逐字一致**（阈值 core 80 / overall 70 / 变异 60、`coreModules` 5 项、阶段范围、扫描面、排除项全部未动）。

### 8.2 验证与关闭（2026-12-02）

**全仓门禁轮次记录（条件④）**

| 轮次 | 启动 | 结论 | 证据 | 定性 |
| --- | --- | --- | --- | --- |
| 第 1 轮 | 15:11 | **RED**（PASS=13 / FAIL=2 / SKIP=2 / ERROR=0 / PENDING=5，ExitCode 1） | `scripts/gates/reports/gate-report-20261202-163920.md`（RunLabel `20261202-151126-5377`，`ConfigSha256 e7d57b92…87bd` 逐字一致，gateSelfTest **201 断言 0 失败 109s**） | ① `unitTest` FAIL = `CatalogDirectoryMigrationIntegrationTest.sameSubjectProductDuplicateFavoriteAndSubscriptionRejected` 报 `Communications link failure`（Testcontainers 共享 MySQL 容器连接抖动）；**单类复跑 7/7 PASS（58s）** = 环境性，非代码回归；② `coverage` FAIL = `<timed out after 2700s>`，out.log 显示已推进至 **25/25 evidence-service**（最后一模块）——预算边界，非本卡改动（前置清理不影响测试耗时） |
| 第 2 轮 | 16:47 | **无报告（轮次作废）** | `build-output/db144-gate2.log`（0 字节）；`%TEMP%\ctds-gate-unitTest-out.log` 时间戳 17:06:50；coverage 段无 out.log | `unitTest` FAIL = `CatalogSemanticSearchBenchmarkIntegrationTest.semanticSearchShouldStayWithinBudgetOnDemoScale`（P95 实测 **653ms > 500ms** 阈值，性能基准用例对机器负载敏感）；**同一模块两轮失败用例不同** = 该模块集成/基准测试在负载下不稳定，非本卡面；门禁进程在 coverage 段期间随系统休眠/重启消失（Docker 容器 Up 时间归零为证），未产出报告，本轮回填时点 20:15 |
| 第 3 轮 | 20:45 | **GREEN**（PASS=15 / FAIL=0 / SKIP=2 / ERROR=0 / PENDING=5，ExitCode 0） | `scripts/gates/reports/gate-report-20261202-220009.md`（RunLabel `20261202-204456-3565`，`ConfigSha256 e7d57b92…87bd` **逐字一致**；gateSelfTest **PASS 201 断言 0 失败 98s**；unitTest PASS；coverage **PASS overall 92.59%（16849/18198）**，core auth 90.77% / crypto 89.74% / did 96.16% / metering-billing 95.18%；mutationTest did 69.34%；sast 0 findings） | 启动前环境：演示容器 sc-mysql/sc-redis/sc-minio 已停（测试零固定端口依赖，已核对）、Docker daemon OSType=linux 保留、无残留 java、空闲内存约 9.5GB。coverage 段耗时约 **2499s**（21:11:11 起 → 末模块 evidence `jacoco.xml` 21:52:50），预算 2700s 内、余量约 201s（7.4%，边界偏紧——登记观察，不在本卡扩面） |

**已确证（与 DB-144 直接相关）**：
- selftest **红相**：S20 五断言失败、其余 196 全绿（`build-output/db144-red-s20.log`）；
- selftest **绿相**：**201 断言 0 失败**（`build-output/db144-green-s20.log`）；
- 门禁第 1 轮 gateSelfTest 段 **PASS 201 断言 0 失败 109s**（`gate-report-20261202-163920.md`），即修复在真实门禁链路中生效；
- `ConfigSha256 e7d57b92…87bd` 与登记值逐字一致（第 1 轮报告头），证明被执行的配置就是登记的 V1.14。

**关闭结论（2026-12-02）**：四条关闭条件全部达成——

| # | 关闭条件 | 证据 | 结论 |
| --- | --- | --- | --- |
| ① | coverage 段启动前清理或隔离 exec（不再 append 陈旧数据） | `run-gates.ps1` coverage 段前置清理块（三个 glob，与报告解析同构）；FAIL 明细附清理失败路径 | ✅ |
| ② | selftest 增补「截断 exec 不导致下一轮 RED」探针 | S20 红相 5 断言失败（`build-output/db144-red-s20.log`）→ 绿相 201 断言 0 失败（`build-output/db144-green-s20.log`）；门禁内 gateSelfTest PASS 201 断言 98s | ✅ |
| ③ | config + selftest + README + ADR-018 留痕 | `gates-config.json` V1.14（新基线 `e7d57b92…87bd`，外部登记于 ADR-018 V1.12 + README + 本卡 + 日志）；`README.md` 基线链/检查项/场景表/工具链/V1.14 条目；`ADR-018` V1.12 | ✅ |
| ④ | 全仓门禁 GREEN | `gate-report-20261202-220009.md`：PASS=15 / FAIL=0 / ExitCode 0，`ConfigSha256 e7d57b92…87bd` 逐字一致，coverage 92.59%，gateSelfTest 201 断言 | ✅ |

**轮次定性**：第 1 轮 RED 两项均为**环境性**（catalog Testcontainers 连接抖动——单类复跑 7/7 PASS；coverage 45 分钟触顶于最后一模块）；第 2 轮因系统休眠作废；第 3 轮（停演示容器、daemon 保留、无残留 java）**GREEN**，同一 `ConfigSha256` 证明被执行的即登记的 V1.14。

**遗留观察（不阻塞关闭、不属本卡扩面）**：coverage 段第 3 轮耗时约 2499s / 预算 2700s（余量 7.4%），属"预算贴近实测"的既有边界（第 1 轮在同等规模下触顶）——若后续测试量继续增长，需另走门禁预算变更流程；本卡不擅自调预算。

### 8.3 推送与建 PR（2026-12-02，编排师指示"进行推送/建 PR"）

- **推送**：`git push -u origin feat/DB-144-门禁coverage残留exec` → 新建远程分支（梢 `23160263`，本地 `main` 未触碰）。
- **PR**：**#64** `fix(gates): DB-144 coverage 段前置清理残留 jacoco.exec（V1.14 + ADR-018 V1.12 + selftest S20）`，base `main`；描述按 `docs/templates/PR描述模板.md`（需求编号与制度依据 / 变更说明 / 自检单五项含关闭条件映射表 / 四项声明 / 业务可读交付说明 / 体量登记）。
- **体量登记（如实）**：相对 `origin/main` 共 10 文件 **343+/12-**；其中本卡改动 8 文件 **276+/9-**（代码与配置 4 文件 101+/9-，文书 4 文件 175+），另有 1 个先行文书提交 `4354d474`（DB-143 合并闭环回填，3 文件 67+/3-，本地 `main` 已有、随本分支一并带上）。有效变更 ≤400 行，未超限。
- **PR 门禁（CI quality-gate）——两轮均 GREEN**：

  | 轮次 | 触发提交 | 结论 | RunLabel / ConfigSha256 |
  | --- | --- | --- | --- |
  | 第 1 轮 | 代码梢 `23160263` | job `gate` **PASS 16m9s**（run `46899668097`）：ExitCode 0 / PASS=14 / FAIL=0 / SKIP=1 / ERROR=0 / PENDING=5 | `20261202-141238-9056` / `e7d57b92…87bd` **逐字一致** |
  | 第 2 轮 | 回填提交 `f03ca72a` | job `gate` **PASS 16m23s**（run `46903198202`）：ExitCode 0 / PASS=14 / FAIL=0 / SKIP=1 / ERROR=0 / PENDING=5 | `20261202-143109-8885` / `e7d57b92…87bd` **逐字一致** |

  RunLabel 为 CI runner 时钟（UTC，对应本地 22:12 / 22:29 起跑）；`ConfigSha256` 与本地登记基线**逐字一致**，证明 CI 执行的即 V1.14。CI 阶段计数与本地第 3 轮（PASS=15 / SKIP=2）的差异源于 CI 无 Docker daemon 的既定环境语义，非本卡改动。
- **未做的动作**：**未合并 PR、未推送 `main`**（合并归编排师另行授权）。
