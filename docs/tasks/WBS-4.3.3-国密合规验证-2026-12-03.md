# WBS-4.3.3 任务卡：国密合规验证（2026-12-03）

| 项 | 内容 |
| --- | --- |
| 来源 | 编排师 **2026-12-03 会话裁定**：先做功能性/非性能包 → 候选面 A 路径 → 明确选定「**A:4.3.3 国密合规验证立卡**」；WBS `docs/C-TDS项目总体实施计划与WBS.md` **行 367**（`4.3.3 国密合规验证｜加密调用路径全覆盖审查 + 算法合规测试报告｜依赖 2.4.6, 3.5.3｜1 会话`） |
| 级别与性质 | L1-4 集成与专项验证**安全合规类**包；**验证与证据类 · 非免设计**（沿 WBS-4.1.1 / 3.8.6 / 3.9.6 先例）；预算 **1 会话**（WBS 行 367） |
| 需求锚点核对 | WBS `:367`（本卡定义）/ `:48`（阶段三测评准备）；上游 **2.4.6 国密封装**（3.1.x 期已验收）与 **3.5.3 加密交付包**（3.5.x 期已验收）；制度锚点 = `docs/adr/ADR-006-国密加密封装契约.md`（§3 唯一入口 / §5.4 不可绕过边界）、`docs/adr/ADR-015-密钥管理服务.md`（§8 SM2 托管与签名）、`docs/specs/C-2.6.3-密钥管理实施.md`、`docs/domain/等保三级控制项映射清单.md` §3.4 + §6 |
| 上游能力边界（只读复用） | **零业务代码改动**：不新增端点 / 表 / 迁移 / 错误码 / 权限点 / 第三方依赖；只做"审查 + 取证 + 报告 + 证据补齐"。24 个 Maven 模块为审查分母（根 `pom.xml` 24 个 `<module>`） |
| 交付物 | ① 两级设计 `docs/designs/WBS-4.3.3-lofi.md` / `-hifi.md`（≤1 天任务卡，两级一并提交、一次确认）；② 合规审查脚本 `scripts/compliance/crypto-usage-audit.ps1`（PowerShell，零新增依赖，产出机器可读清单）；③ 合规验证报告（落位见 §三 Q1）；④ 审查走查单 `docs/manuals/WBS-4.3.3-国密合规验证-走查单.md`（业务可照着核对）；⑤ 证据补齐：SM2 确定性向量（Q2）+ `Sm4ServiceV1RegressionTest`（Q5）；⑥ 任务卡 §五~§八 + 台账 + 开发日志 |
| 关闭条件（9 条） | ① **✅ 2026-12-03 达成**——两级设计经编排师**一次确认**（会话回复"全部按建议" = Q1~Q5 均采推荐 A），lofi/hifi 转 **V1.0 = 编码契约即时生效**；② **24 模块全覆盖判定**：每个模块必须有明确判定（有国密调用 / 无密码学调用 / 有非国密密码学调用），缺口零遗漏，判定可被脚本复算；③ 调用点清单与源码**逐条可核**（文件路径 + 行号），抽样复核一致率 100%；④ 算法合规测试**逐算法出结论**（SM2 / SM3 / SM4 各自的向量来源、覆盖项、未覆盖项）；⑤ 非国密使用**分类定论**（合规豁免依据 / 已登记缺口 / 需整改），不得只列不判；⑥ **零业务代码改动**（`src/main` 与前端 `src` 零改动，测试与脚本除外）；⑦ **零门禁配置改动**（不新增门禁阶段、不改 `scripts/gates/`；**例外** = 2026-12-03 编排师裁定 A 授权的 `coverage.timeoutSeconds` 2700→3600s 变更，已走 ADR-018 变更流程留痕〔申请卡 + config V1.15 + ADR-018 V1.13 + README〕，不新增/关闭阶段、阈值/扫描面/五态零改动——见 §五、§七 与申请卡）；⑧ 4 视角评审 + 独立复审 PASS（零未处置 P1/P2）；⑨ 编排师业务验收通过 + 台账与日志回填 |
| 分支 | `feat/WBS-4.3.3-国密合规验证`（自本地 `main` 梢 `b0b03ebb` 开立） |
| 设计文件 | `docs/designs/WBS-4.3.3-lofi.md`（业务可读行为清单）/ `-hifi.md`（编码契约：审查口径表 / 清单字段 / 报告章节 / 向量来源与红线 / 边界与异常）；状态 = **V1.0（✅ 2026-12-03 "全部按建议" = Q1~Q5 采推荐 A，一次确认生效 = 编码契约）** |
| 纪律声明 | 只审查与取证，**不实现任何密码学逻辑**（AGENTS 红线 7）；**报告中零真实密钥、零生产数据、零个人信息**（只出现密钥编号 keyRef 与算法参数，密钥材料一律不出现）；审查**只读**源码，不修改被测模块；`scripts/compliance/` 严禁对非本机环境执行；SM2 向量**禁止凭记忆写入**（见 Q2） |

---

## 一、现状证据与实证（只读盘点，2026-12-03 立卡时完成）

### 1.1 国密实现收敛事实（正证据）

1. **单点收敛**：全仓主源码密码运算仅存在于 `common/crypto`——BC 轻量 API 直用、**不注册全局 JCE Provider**；`Cipher.getInstance` / `KeyGenerator.getInstance` / `MessageDigest.getInstance("SM3")` / `java.security.KeyPairGenerator` / `hutool` **全仓主源码 0 命中**。
2. **唯一门面**：`Sm2Service`（`sm2p256v1` + 密文 `C1C3C2` + DER 签名）、`Sm3Service`（64 位小写 hex）、`Sm4Service`（SM4/GCM/AEAD + 12B 随机 IV + `CTSE` 信封）。信封已版本化 v1/v2（v2 追加 4B 密钥版本），密钥轮换语义有测试锚定。
3. **调用面**（10 个模块直接引用）：`common/crypto` 本体、`std-adapter`（互认验签）、`services/kms`（根密钥信封 + SM2 托管签名）、`services/subject-service`（证照/法人信息加密 + SM3 摘要）、`services/contract-service`（成交文本 SM4 + 条款框架 SM3）、`services/evidence-service`（仅 SM3 三摘要）、`services/delivery-service`（SM4 加密交付包 + SM3 校验头）、`services/did`（本地 SM2 验签，签名经 KMS HTTP）、`services/connector-service`（凭证 SM4 文本加密）、`services/example-service`（示例文本加解密）。
4. **零调用面**（主源码 0 命中）：`gateway-service`、`catalog-service`、`space-service`、`metering-billing`、`connector-sdk`，以及 `common` 下除 `crypto` 外的 9 个模块（含 `common/auth` 的 HS256 属非国密，见 1.2）。
5. **密钥材料零明文**：生产侧配置一律环境变量占位（`${CTDS_KMS_ROOT_KEY:}` / `${CTDS_DB_PASSWORD:}` / `${CTDS_GATEWAY_JWT_SECRET:}` 等）；KMS 根密钥空值或非 16B **启动即失败**（fail-fast，无明文默认口令）；仓库无 `*.keys` 文件；硬编码密钥仅存在于 **test scope**（`TestKeys` / `TestTokens` / `ConnectorTestSupport` / DID 伪密钥常量）。

### 1.2 非国密与旁路事实（须定论项）

| # | 事实 | 证据 | 性质 |
| --- | --- | --- | --- |
| ① | 网关 JWT 用 **HS256**（HMAC-SHA256），非国密 | `common/auth/src/main/java/com/ctds/common/auth/GatewayAuthAutoConfiguration.java:56` | 鉴权签名算法，需分类定论（Q3） |
| ② | 向量缓存文本摘要用 **SHA-256** | `common/vector-store/src/main/java/com/ctds/common/vectorstore/EmbeddingTexts.java:51` | 内部索引寻址用，非业务保密面（Q3） |
| ③ | **TLS 传输加密缺口 G-01** 未落地 | `docs/domain/等保三级控制项映射清单.md` §6（G-01）；`docs/designs/WBS-2.6.3-hifi.md:108` | 已登记缺口，本卡不整改 |
| ④ | KMS ↔ 业务为**内网明文 HTTP** | `docs/designs/WBS-2.6.3-hifi.md:108`；`KmsKeyProvider` 走 `ctds.crypto.kms.base-url` | 已登记缺口，本卡不整改 |
| ⑤ | 交付"接收方密钥分发"未实现；>64MiB 文件加密不支持（硬上限，流式分块未做） | `docs/domain/数据分类分级规范.md:174`；`Inputs.java:12`（`MAX_INPUT_BYTES = 64MiB`）；`docs/designs/WBS-3.5.3-hifi.md:309` | 能力缺口，本卡只登记 |

### 1.3 算法合规证据现状（缺口）

1. **SM3**：`ComplianceVectorTest` 覆盖 GB/T 32905 示例 1/2 + 空输入稳定性。
2. **SM4**：覆盖 GB/T 32907 附录 A 例 1（单块）+ 例 2（百万次迭代链）。
3. **SM2：无 GB/T 32918 标准向量**——`ComplianceVectorTest.java:14-23` 自述"标准原文站点不可达，数值由 OpenSSL 3.5.5 / BouncyCastle 1.85.2 / Python gmssl 三重实现交叉计算一致后锁定；**SM2 GB/T 32918 固定 k 向量未写入，明确登记为 4.3.3 前置补齐义务**"。SM2 现有断言仅为结构 / 往返 / 篡改 / 非法入参。
4. **设计点名测试缺失**：`docs/designs/WBS-2.6.3-hifi.md:93` 列出的 `Sm4ServiceV1RegressionTest` 在仓库中**不存在**（v1 信封回归仅由 `Sm4ServiceRotationTest.localFilePathEnvelopeStaysV1` 间接覆盖）。
5. **无量化产物**：无按算法 / 分支的覆盖率统计，无机器可读的"国密调用路径清单"文件——WBS 行 367 要求的"全覆盖审查"目前**没有可核验载体**（本卡存在理由）。
6. **本机工具实测（2026-12-03 立卡段，决定 Q2 可行性）**：`openssl` 不在 PATH、Python `gmssl` 未安装、`pwsh` 7.7.0 可用 → **跨实现互操作验证本机不可做**，只能做"回归基准线"，且必须在报告如实标注（不得以"三重交叉一致"追认本次 SM2 证据）。

### 1.4 既有合规文档盘点（复用而非重写）

`ADR-006`（§3 决策 + §5.4 不可绕过边界）、`ADR-015`（§8 SM2 托管签名）、`ADR-023`（§2.4 加密交付包，下游 4.3.3 指向 `:101/:133`）、`docs/designs/WBS-2.4.6-hifi.md`（B1~B12 行为清单）、`WBS-2.4.6-lofi.md:28`（"测试即 4.3.3 报告基础材料"）、`docs/specs/C-2.6.3-密钥管理实施.md`、`docs/domain/等保三级控制项映射清单.md` §3.4/§6、`docs/domain/数据分类分级规范.md`（L3/L4 矩阵 + 国密密钥材料分级）。
**无**独立"合规报告/审查清单"文档，**无** `docs/reports/` 目录 —— 报告载体是本卡首个落地物（Q1）。

---

## 二、范围

### 做（D1~D6）

| # | 内容 |
| --- | --- |
| D1 | **加密调用路径全覆盖审查**：以 24 个 Maven 模块为分母，逐模块判定"有国密调用 / 无密码学调用 / 有非国密密码学调用"，输出机器可读清单（脚本生成，字段见 hifi §3）+ 人工判定结论（每模块一条，含调用点文件:行与用途一句话） |
| D2 | **审查脚本**：`scripts/compliance/crypto-usage-audit.ps1`——只读扫描主源码集（排除 `target/`），产出清单文件与汇总计数；**不接入门禁、不改 `scripts/gates/`**（Q4） |
| D3 | **算法合规测试报告**：SM2 / SM3 / SM4 逐算法给出"向量来源 + 覆盖项 + 未覆盖项 + 结论"；SM2 向量按 Q2 裁定补齐；`Sm4ServiceV1RegressionTest` 按 Q5 裁定补齐 |
| D4 | **非国密使用定论**：§1.2 五项逐条给出分类（合规豁免 / 已登记缺口 / 需整改）+ 依据（ADR 条款或规范条目）；**本卡不整改**，整改建议入债务登记簿 |
| D5 | **审查走查单**：面向不写代码的验收人，给出"如何自己核对报告没有注水"的步骤（抽样点、复算命令、预期数字） |
| D6 | **文书**：报告落位（Q1）、台账登记（4.3.3 行 + 缺口跟踪项）、WBS 进度行更新建议、剧本影响结论（必须回答）、开发日志 |

### 不做（N1~N6）

- **N1** 不实现、不修改任何密码学逻辑（红线 7）；不改 `common/crypto` 的算法、信封格式、错误码。
- **N2** 不整改 §1.2 五项（HS256 / SHA-256 / TLS G-01 / KMS 明文 HTTP / 密钥分发缺失）——整改扩面到鉴权、网关、部署与运维，超 1 会话预算，一律登记跟踪。
- **N3** 不新增门禁阶段、不改门禁配置与阈值（红线 3）；审查脚本不接入 CI。
- **N4** 不做渗透测试与对抗用例（归 4.3.2）、不做国产化兼容（归 4.4.1）、不做性能（归 4.2.x）。
- **N5** 不新增业务端点 / 表 / 迁移 / 错误码 / 权限点 / 前端界面 / 第三方依赖。
- **N6** 不修改既有验收剧本（12 份剧本业务判定零变更；本卡只新增走查单）。

---

## 三、立项前置决策（✅ 编排师 2026-12-03 裁定 **Q1~Q5 均采推荐 A**；留痕 = 本节 + 台账 + 日志 `-1205`）

| # | 决策点 | 推荐 | 备选与败因 |
| --- | --- | --- | --- |
| **Q1** | 报告落位与载体 | **A：新建 `docs/reports/` 目录**，报告 `docs/reports/WBS-4.3.3-国密合规验证报告-2026-12-03.md` | B 放 `docs/reviews/`（该目录语义是"评审报告"，与"合规验证报告"混淆，且历史评审报告中含过程性结论）；C 放 `docs/domain/`（领域规范目录，报告是时点产物非规范，混放会误导后续引用） |
| **Q2** | SM2 标准向量 | **A：做"回归基准线"（固定私钥 + 固定 k + 固定消息 → 锁定 r/s 与公钥点）**，报告与测试注释**逐字标注"自造固定值的回归锚点，非 GB/T 32918 附录示例"**；跨实现互操作**登记缺口**（本机实测无 OpenSSL / 无 Python gmssl，做不到就不写） | B 仅登记缺口不补（则 4.3.3 的"算法合规测试报告"缺 SM2 一项实质证据，WBS 目标未达成）；C 等标准原文（无排期、无来源渠道，等于 B 且更模糊）；**禁止凭记忆誊写标准值**（前次自述纪律 + 本次红线） |
| **Q3** | 非国密使用口径 | **A：分类 + 依据 + 登记，本卡零整改**（HS256 记"鉴权算法，非数据保密面，依据 ADR-005 鉴权基线"；SHA-256 记"内部索引寻址，非保密面"；TLS/KMS 明文/密钥分发记"已登记缺口 G-01 等，承接对象另列"） | B 连带把 JWT 改为 SM2 签名：扩面到网关鉴权 + 前端 + 全部网关用例，超预算且属架构变更；C 只列不判：违反验收标准 ⑤ |
| **Q4** | 自动化守卫 | **A：独立脚本 `scripts/compliance/` 产出清单，不接门禁** | B 接入 sast 门禁做"禁止绕过"拦截：属门禁配置变更，须走变更流程（ADR-018），本卡不为它扩面；C 纯人工清点：不可复算，与验收标准 ②③ 冲突 |
| **Q5** | `Sm4ServiceV1RegressionTest` | **A：补齐**（设计点名缺失，v1 信封逐字节回归成本低，是 4.3.3 报告的直接证据） | B 不补仅登记：设计文档与实现不一致状态延续，评审①必提；成本极低故不采 |

---

## 四、验收标准

1. **全覆盖可核**：24 模块 × 三类判定，清单中每模块行数与根 `pom.xml` 模块数一致（脚本断言），零遗漏、零"未判定"。
2. **调用点可核**：清单中每条调用点含"文件路径 + 行号 + 使用的方法 + 用途一句话"；抽样 ≥10 条逐条复核一致率 100%。
3. **算法合规逐项出结论**：SM2 / SM3 / SM4 各含"向量来源声明 + 标准条目对应 + 覆盖项清单 + 未覆盖项清单 + 结论（达标 / 有条件达标 / 未达标）"；SM2 向量按 Q2-A 落地且来源标注诚实。
4. **非国密五项有定论**：每项含"分类 + 依据条款 + 处置（本卡不整改 → 承接对象）"。
5. **零越界**：`src/main` 与前端 `src` 零改动（`git diff` 可验）；零新增端点/表/迁移/错误码/权限点/依赖；`scripts/gates/` 与门禁配置零改动（**例外** = 2026-12-03 编排师裁定 A 授权的 `coverage.timeoutSeconds` 2700→3600s，走 ADR-018 变更流程；阈值/阶段/扫描面/五态零改动）。
6. **红线**：报告与脚本输出**零真实密钥、零口令、零个人信息、零生产数据**（只出现 keyRef 编号与算法参数）；密钥扫描门禁（secretsScan）保持 GREEN。
7. **测试**：新增证据测试全绿 + `common/crypto` 全量回归绿 + checkstyle 0 违规；测试先行红→绿闭环留痕。
8. **走查单可执**：覆盖报告每条核心结论的复核入口（含复算命令与预期数字），业务验收人可独立执行。
9. **门禁**：全仓门禁单发 GREEN（`ConfigSha256` 与最近 GREEN 基线逐字一致、coverage ≥ 最近基线）。
10. **流程**：4 视角评审 + 独立复审 PASS（零未处置 P1/P2）；剧本影响结论已给出；台账 + 日志回填。

---

## 四之一、4 视角评审循环 1（2026-12-04 10:29 落盘）

**执行方式**：单发串行、4 个独立只读子智能体（新鲜上下文，互不通气），各加载 `docs/manuals/ai-review/cards/01~04`；对象 = 编码段 `c93bb8f5`（7 文件）+ 门禁变更段 `9b6c81d9`（6 文件）+ 报告/走查单/脚本；零 P0。

| 视角 | verdict | findings | 摘要 |
| --- | --- | --- | --- |
| ① 规格与设计符合性 | **FAIL** | P1×1 + P2×5 | 数字与产物高度同源（24 模块 / 193 明细 / G161+P32 / G0=1 G1=9 G2=2 G3=12 / RunId 全复算吻合）；**未实现项 = 报告缺 ADR-006 §3/§5.4「唯一入口不可绕过」结论段** |
| ② 安全与供应链 | **PASS** | P2×5 | 零密钥泄露、零自实现密码学、脚本纯只读无网络且 fail-closed、门禁仅延长 coverage 上限（阈值/阶段/扫描面零放水）、`ConfigSha256` 与报告逐字一致 |
| ③ 一致性与重复 | **FAIL** | P1×1 + P2×8 | 落位与写法合规、报告数字自洽；**P1 = 任务卡三处「零门禁配置改动」无条件表述与本卡已落地的授权变更自相矛盾（卡内口径冲突）** |
| ④ 测试质量 | **PASS** | P2×4 | A1~A4 / B1~B4 均为真断言（逐字节 hex 比对 + 验签双向 + IV/body 互异）；12+4=16 例、模块 67 例与静态点数算术一致；无调试输出/跳过/死代码 |

**findings 汇总（去重后）**：

| 级 | # | 对象 | 问题（证据） |
| --- | --- | --- | --- |
| **P1** | 1 | `docs/reports/WBS-4.3.3-国密合规验证报告-2026-12-03.md` | 全文 0 次引用 ADR-006 §3/§5.4，无「是否存在绕过路径」结论段（唯一命中 = §6 GAP-07「ADR-006 演进」）；任务卡 §六 追溯矩阵第 3 行落点「报告 §2 判定 + §4 旁路结论」未落地 → ①判未实现项；附带 hifi §3 §4 必填要素需补该条 |
| **P1** | 2 | `docs/tasks/WBS-4.3.3-国密合规验证-2026-12-03.md` | 关闭条件⑦（:10）、验收标准 5（:95）、追溯矩阵「零门禁改动」（:122）三处无条件表述 vs 本卡实际改动 `gates-config.json` V1.15 + `scripts/gates/README.md`（§五 :109 / §七 :131 自证）→ 卡内自相矛盾，台账销项有被机械比对判违背之风险 |
| P2 | 3 | `docs/tasks/WBS-4.3.3-门禁coverage超时预算变更申请-2026-12-03.md:75` | 引用日志 `-26-12-04-0055.md` 不存在（实际 `-0049`）；①②③ 均命中，已实测全库仅此 1 处 `0055` |
| P2 | 4 | 任务卡 `:108` | 上一基线哈希尾字写作 `e7d57b92…b7bd`，ADR-018/申请卡/README 为 `…87bd`（笔误） |
| P2 | 5 | `scripts/gates/README.md:146` | 同段并存「V1.13 起 unitTest 与 coverage 均设为 2700 秒」与「coverage 3600 秒〔V1.15〕」，旧句未加历史限定；另 33%（分母 2705s）/ 23%（分母 3600s）两种余量口径无分母说明 |
| P2 | 6 | 报告 §1.2 / §4 | 声明「P 类 32 处」而 §4 仅定论 2 项（另 30 处为 import/注释行），缺计数口径说明；hifi §1.4「G0 实现本体另行单独审查内部合规」无显式落点（26 处 BC/SecureRandom 未给定论句） |
| P2 | 7 | `Sm4ServiceV1RegressionTest.java:70-76` | B4 含 3 条非信息性断言：`:74` `ivOf(v2).hasSize(12)` 恒真（`CipherEnvelope.ivOf` 恒返回 `new byte[IV_LEN]`）、`:70` 与 `:75-76` 代数等价 → 未逐字节证明「去段后其余一致」 |
| P2 | 8 | `ComplianceVectorTest.java:39` | 类注释仍写「标准原文逐字核对由 4.3.3 补齐」，与本卡 GAP-02「不补齐、登记跟踪」不一致（过期承诺） |
| P2 | 9 | 报告 §5 / 日志 -1552 | 红→绿闭环仅"声明"：`build-output/w433-*.log` 已不在工作区，且未列 6 个红相失败用例名；A3/A4 红因 = 占位公钥非法（非判别逻辑被演示），报告易被误读 |
| P2 | 10 | `Sm4ServiceV1RegressionTest` | B1/B2 与既有 `Sm4ServiceRotationTest.localFilePathEnvelopeStaysV1` / `CipherEnvelopeV2Test.v1LayoutUnchanged` 近似重复；`SingleVersionKeys` 与 `VersionedTestKeys`、`KEY_16` 与 `TestKeys.KEY_16` 重复（③） |
| P2 | 11 | `scripts/compliance/` | 无 README（`scripts/` 下 deploy / gates / pipeline 三个子目录均有）；脚本 `$ExcludedDirs` 与门禁 `secretsExcludePaths` 为两套不同步排除清单；硬化项 = 排除列表仅展示未参与过滤、`-Recurse` 无符号链接守卫、三产物非原子写（②③） |
| P2 | 12 | 报告 §4④ / 等保清单 | GAP-03 与等保清单既有 `G-01`（含组件→KMS 明文）`G-03`（SAST 未启用）编号空间混用；等保清单 `:48`「组件已实现并过国标向量测试」与报告「非原文逐字核对」口径相左（既有文字，本卡未回溯） |
| P2 | 13 | 门禁报告 `:29` | 变异测试面不含 `common/crypto`（仅 did 95/137）→ 新增锚点断言无变异反证；coverage 仅模块级（沿 GAP-05） |

**本段判定**：①③ FAIL → 进入修复批（P1 两条必修；P2 按"采纳 / 登记跟踪"分流，处置见日志 `-1029`）；②④ PASS。

## 四之二、评审修复批（2026-12-04，循环 1 修复）

| # | 处置 | 落点 |
| --- | --- | --- |
| P1-1 | **已闭环**：报告新增 §4.1「唯一入口不可绕过结论（ADR-006 §3/§5.4）」——逐项核对 G1 九模块经门面、自建 JCE 路径 0 命中（`Cipher.getInstance` / `KeyGenerator.getInstance` / `KeyPairGenerator` / `MessageDigest.getInstance("SM3")`）、G0 实现本体内部口径、旁路自实现 0 迹象，并附方法边界（静态扫描局限 → 归 4.3.2）；hifi §3「§4 必填要素」补该条 | 报告 §4.1 / hifi §3 |
| P1-2 | **已闭环**：关闭条件⑦、验收标准 5、§六 追溯矩阵三处补「经 ADR-018 授权的 coverage 超时预算变更除外」但书 | 本卡 §表头 / §四-5 / §六 |
| P2-a | 采纳：申请卡 §七-6 日志指针 `-0055` → `-0049`（注明原引笔误） | 申请卡 |
| P2-b | 采纳：`§五` 门禁复跑段 `e7d57b92…b7bd` → `…87bd` | 本卡 §五 |
| P2-c | 采纳：`scripts/gates/README.md` 超时预算节旧句改「`unitTest` V1.13 起 2700 秒、`coverage` V1.15 起 3600 秒（V1.13 时两者均 2700，已由 V1.15 取代）」；申请卡 23% 补分母并注明与 33% 等价 | README / 申请卡 |
| P2-d | 采纳：报告 §1.2 补 P 类 32 处构成与计数口径（BC import 24 / SecureRandom 4 / SecretKeySpec 2 + javax.crypto 1 / MessageDigest 1，业务侧实际使用 4 处）；§6 补 GAP-nn 与等保 G-nn 两套编号说明 + GAP-01/03 映射 + GAP-02 措辞回溯注 | 报告 §1.2 / §6 |
| P2-e | 采纳：`ComplianceVectorTest` 类注释「由 4.3.3 补齐」改为「未补齐、已登记 GAP-02」 | 测试注释 |
| P2-f | 采纳：报告 §5 补 Surefire 摘录（67 / 12 / 4 例）+ 红相 6 例用例名 + A4 判别力未由红相演示的诚实说明 + 红相产物 gitignored 说明 | 报告 §5 |
| P2-g | **已强化**：B4 删 1 条恒真断言（`ivOf().hasSize`）+ 2 条等价长度断言，改为「同一 IV/body 经 `build`/`buildV2` 构造，去掉 4B 版本段后 IV+密文+标签逐字节相等」+ `constructedV1 == v1` 反证；顺带复用 `TestKeys.KEY_16`（删本地重复常量）；hifi §4.2 B4 就地补正留痕 | `Sm4ServiceV1RegressionTest` / hifi §4.2 |
| 登记跟踪 | ① B1/B2 与既有 `Sm4ServiceRotationTest.localFilePathEnvelopeStaysV1` / `CipherEnvelopeV2Test.v1LayoutUnchanged` 近似重复 + `SingleVersionKeys` 与 `VersionedTestKeys` 夹具重复；② `scripts/compliance/` 无 README、排除清单与门禁双轨、脚本硬化三项（排除列表仅展示 / 无符号链接守卫 / 三产物非原子写）；③ `common/crypto` 未入变异测试面；④ 等保清单 `:48`「过国标向量测试」措辞回溯（已入报告 GAP-02 行，改写归测评资料批次） | 收口段入债务登记簿 |

**修复批验证**：`mvn -B -ntp -pl common/crypto test checkstyle:check` → **67 例 0 失败 0 跳过 / 12 例 + 4 例 / checkstyle 0 / BUILD SUCCESS**（`build-output/w433-fix-crypto.log`）。

**修复批门禁（验收标准⑨）**：**未达成（RED）**——两次单发全仓门禁均未取得 GREEN，归因 **主机执行速度下降（非交付面）**：① 首次（`gate-report-20261204-131340`，PASS=13 FAIL=2）= 与前一次被清理进程树的残留并发 → `gateSelfTest` 306s、`unitTest` 2704s 双超时；② 清理 23 个 `jacoco.exec` 且确认无 java/mvn 后单发（`gate-report-20261204-154558`，RunLabel `20261204-132908-5135`，PASS=11 FAIL=4）= `gateSelfTest` 306s 超时、`unitTest` 2704s 超时（**已推进至 25/25 evidence-service，日志内 2253 例零失败零错误**）、`coverage` 3615s 超时（**同样到 25/25**）、`frontendTest` 1 例失败（既有 `MainLayout.spec.ts`「顶栏退出（WBS-2.4.12 B8）」`expected 'dashboard' to be 'login'`，**该文件单跑 17/17 通过**，判定慢机器下的 `vi.waitFor` 时序 flake）；其余 11 段 PASS（含 secretsScan 3287 文件 0 命中、structure/devLog/adr、compile/lint、前端 typecheck/lint、mutationTest 69.34%、sast 0 findings）、`ConfigSha256 = 6553fe1b…1923` 逐字一致（配置零漂移）。**归因证据**：同一 `selftest.ps1`（201 断言不变、无并发、无门禁）单跑实测 **约 480~494s**（14:58:25→16:06:39），历史 101~108s → 主机执行速度下降约 4.5 倍；CPU 平均负载 19%（24 核）、Defender 未在扫描、磁盘与内存充足，属主机层环境劣化（非本卡代码）。**按"两错即清"停止第三次重跑**，待编排师裁定后续路径（择时/恢复主机后重跑，或走 ADR-018 评估执行层预算）。

**门禁第三次单发（主机恢复后，2026-12-04 20:37 → 21:50）**：编排师裁定**路径 A（择时重跑，不改门禁配置）** → 计时探针 `selftest.ps1` 单跑 **201 断言 0 失败 / 131s**（劣化期 480~494s、历史 108s → 主机整体执行速度已恢复）→ 单发全仓门禁（计划任务 `CTDS-Gate-W433Rerun3`、唯一进程、**4352s**、exit 1）→ 报告 `scripts/gates/reports/gate-report-20261204-215006.md`（RunLabel `20261204-203735-7154`）：**PASS=13 / FAIL=2 / SKIP=2 / ERROR=0 / PENDING=5 → RED**，`ConfigSha256 = 6553fe1b…1923` 与登记基线逐字一致（配置零漂移）。**本次零超时**，两处 FAIL 均为**真实用例失败**：① `unitTest` = `catalog-service` 261 例中 1 例失败 —— `CatalogSemanticSearchBenchmarkIntegrationTest.semanticSearchShouldStayWithinBudgetOnDemoScale:91`「10k 稳态 P95 ≤ 500ms」**实测 P95 = 1354ms**；② `coverage` 同批测试复跑同例失败（连带）。**三项判别取证**：(a) 该用例单跑 #1 **P95 1440ms（FAIL，coldStart 21.3s）**、单跑 #2 **P95 106ms（PASS，coldStart 9.7s）** → 同代码同数据下环境态差异 3~13 倍，**阈值 500ms 在"容器冷/慢态"下不足，常态下余量约 4.7 倍**；(b) 同模块同容器机制的关键词基准 `CatalogSearchBenchmarkIntegrationTest` **PASS，P95 52~95ms**（历史 45~57ms）→ 排除模块/DB/主机 IO 全面劣化；(c) `catalog-service` 主源码最后变更 = `313c119b`（2026-11-28），本批改动仅 `common/crypto` 测试 → **与本卡交付面无关**。**判定**：属**他卡（WBS-3.10.2）性能基准用例的环境敏感性 + 阈值余量不足**（机制性），本卡**不擅自改动他卡用例、门禁阈值或跳段**（削门禁/越界均禁止），验收标准⑨ **仍未达成** → 上报编排师裁定（建议路径见日志 `-2208`）。**编排师裁定（2026-12-04）= 路径 A**：① 登记缺陷 **DB-145**（台账 §二，S2，责任对象 = 该性能基准用例，承接口径见该行关闭条件）；② 本卡凭「零超时 + `ConfigSha256` 零漂移 + `common/crypto` 定向 67 例全绿 + 他卡反证三项」进入**独立复审与验收**，门禁 GREEN 列为**后续补证项**（随 DB-145 关闭条件兑现，非本卡交付前置）；③ AI **未改他卡用例、未改门禁阈值、未跳段**（红线 3/4）。

**独立复审（2026-12-04，只读子智能体，对象 = 修复批 7 文件未提交改动）**：**PASS** —— 9 项 findings 逐项闭环（P2-g 经全文实测：B4 断言 7 → **10** 条〔净 +3〕，删除项确为恒真 / 代数等价，新增 `constructedV1 == v1` 整信封等值具判别力）、**零越界**（diff 恰 7 文件；`scripts/gates/*.ps1` 与 `gates-config.json` 零改动；`src/main` 零改动）、**零削弱**（无删例、无 `@Disabled` / `assumeTrue`、无断言放松、hifi §4.2 B4 条款保留并强化）。**5 项 P3 观察项处置**：① **采纳**（报告 §4.1「全仓仅 1 处」→「主源码仅 1 处」）② **补正说明**（日志 `-1610` 称「原 7 条 → 现 11 条」，实测 B4 现 **10 条**、全文 19 条；差额 = 版本位差异由真实信封断言 `:68-69` 覆盖未单列）③④⑤ 登记跟踪（`headerLenOf` 断言判别力弱不列入"强化增量"表述 / 真实 v2 魔数改由"构造侧 + 结构侧"两分覆盖 / 旧哈希尾字 `b7bd` 与 finding 旧行号留存于历史日志，后续引用一律用 `87bd` 与现行行号）。

---

## 五、交付物与当前状态

- 交付物：两级设计（V0.9 待确认）/ 审查脚本 / 合规验证报告 / 走查单 / 证据补齐测试 / 任务卡回填 / 台账 / 日志。
- 当前状态：**编码段（2026-12-03）**——确认段已于 `192bf3a1` 落盘（两级设计 V1.0 = 编码契约）；编码段产出：测试先行红→绿（SM2 锚点 A1~A4 + SM4 v1 回归 B1~B4）、审查脚本 `scripts/compliance/crypto-usage-audit.ps1`（RunId `20261203-133439`：24 模块 / 193 条明细）、报告 `docs/reports/WBS-4.3.3-国密合规验证报告-2026-12-03.md`、走查单 `docs/manuals/WBS-4.3.3-国密合规验证-走查单.md`；hifi §1.3/§8 已就地补正（行级口径 / Surefire 逗号）；**门禁未 GREEN**——首跑 `gate-report-20261203-151659` RED=仅 coverage 段 2700s 超时（已推进至末模块，14 段 PASS、用例零失败）；按红灯流程单发复跑一次，进程在 unitTest 段启动后异常终止（无报告、无阶段日志），按"两错即清"停止，**待新会话复跑或编排师裁定 timeout 预算变更**；未推送。
- 当前状态（门禁复跑段，2026-12-03 22:19）：**门禁复跑单发跑完，仍 RED，与首跑同型**——`gate-report-20261203-221941.md`（RunLabel `20261203-210016-3098`）PASS=14 / FAIL=1 / SKIP=2 / ERROR=0 / PENDING=5（PENDING 全为既存 toolchain 挂起）；唯一 FAIL 仍是 coverage 段 **2705s TIMED OUT**，已跑到最后一个模块 `services/evidence-service` 测试尾部，**318 条类汇总行 Failures/Errors 全 0**；`ConfigSha256 = e7d57b92…87bd` 与 GREEN 基线逐字一致（门禁配置零改动）；mutationTest PASS（kill rate 69.34%，95/137）、sast PASS（0 findings）、unitTest 1414s PASS。**结论 = 门禁执行层预算不足（机制性），非本卡交付面缺陷**；按"两错即清"停止，不改配置、不跳段、不以超时推断 GREEN，**上报编排师裁定 coverage 超时预算变更（须走 ADR-018 变更流程，建议 2700→3600s，只延长执行上限、不放宽判定阈值）**；未推送。证据与续点见日志 `docs/logs/Ctds-项目开发日志-26-12-03-2227.md`。
- 当前状态（门禁变更落地段，2026-12-04 00:46）：**编排师裁定 A → 门禁变更流程落地 → 门禁 GREEN，交付门槛达成**。① 变更落盘：申请卡 `docs/tasks/WBS-4.3.3-门禁coverage超时预算变更申请-2026-12-03.md` + `gates-config.json` **V1.14→V1.15**（`stages.coverage.timeoutSeconds` 2700→**3600s** 唯一判定相关键位改动 + `coverage.note` + `changeLog` + `version`）+ ADR-018 **V1.13** + `scripts/gates/README.md` 同步（`run-gates.ps1` / `selftest.ps1` **零改动**；判定阈值 core 80 / overall 70 / 变异 60、阶段范围、扫描面、五态与退出码语义零改动）；新基线 `ConfigSha256 = 6553fe1b…1923` 外部登记（申请卡/ADR/README/本卡/日志）。② 变更后 selftest 单跑 **201 断言 0 失败**（101~108s）。③ 单发全仓门禁复跑（RunLabel `20261203-231124-5139`，23:11:24 → 00:46:05，**5681s**，exit 0）= **GREEN**：PASS=**15** / FAIL=**0** / SKIP=2 / ERROR=0 / PENDING=5，报告 `scripts/gates/reports/gate-report-20261204-004604.md`；coverage **PASS overall 92.59%（16850/18198）**、core [auth 90.77% / crypto 89.74% / did 96.16% / metering-billing 95.18%]，coverage 段实测约 **2770s**（末模块报告 00:39:30，旧 2700s 上限差 ~70s 即超 = 与超时归因自洽）；unitTest PASS（2022s）、mutationTest PASS（69.34%，95/137）、sast PASS（0 findings）、前端三段 PASS、secretsScan 3279 文件 0 命中、gateSelfTest 201 断言 101s；**`ConfigSha256 6553fe1b…1923` 与登记基线逐字一致**。④ 结论：验收标准 ⑨（门禁 GREEN）达成，**下一关口 = 4 视角评审**；未推送。
- 当前状态（门禁第三次单发段，2026-12-04 21:50）：**编排师裁定路径 A（择时重跑）→ 主机已恢复（selftest 131s）→ 单发全仓门禁仍 RED，但根因已定位到他卡性能基准用例**。① 探针：`selftest.ps1` 单跑 201 断言 0 失败 / **131s**（劣化期 480~494s / 历史 108s）。② 全仓门禁（RunLabel `20261204-203735-7154`，20:37:35 → 21:50:07，**4352s**，exit 1）= **RED**：PASS=13 / FAIL=2 / SKIP=2 / ERROR=0 / PENDING=5，报告 `gate-report-20261204-215006.md`，`ConfigSha256 6553fe1b…1923` 零漂移；**零超时**，FAIL = `unitTest`（`CatalogSemanticSearchBenchmarkIntegrationTest` P95 **1354ms** > 500ms，catalog-service 261 例中唯一失败）+ `coverage`（同例连带）。③ 判别实验：该用例单跑 #1 P95 **1440ms** / #2 P95 **106ms**；关键词基准 P95 **52~95ms** 正常；catalog 主源码最后变更 `313c119b`（11-28）→ **非本卡交付面、非全面劣化，属该基准用例对容器冷/慢态敏感（阈值余量常态 4.7 倍、慢态不足）**。④ 处置：不擅自改他卡用例/门禁阈值/跳段，**上报编排师裁定**；**裁定结果 = 路径 A（2026-12-04）**：登记 **DB-145**（台账 §二）+ 本卡凭证据链进入独立复审与验收，门禁 GREEN 转后续补证项；验收标准⑨ 本卡交付面**判定为不阻塞**（验收口径变更须 PO/编排师确认，见日志 `-2208`）；未提交、未推送。续点见日志 `docs/logs/Ctds-项目开发日志-26-12-04-2208.md`。
- **验收段（2026-12-05，编排师"验收通过"）**：**WBS-4.3.3 修复批验收通过**——验收对象 = 修复批内容质量（`common/crypto` 定向 **67 例 0 失败 0 跳过** + checkstyle 0）+ **独立复审 PASS**（9/9 findings 闭环、零越界 7 文件、零削弱）；**门禁 GREEN 按 2026-12-04 裁定 A 转为后续补证项**（随 **DB-145** 关闭兑现，不写入任何"已达成"表述，绿灯不失真）；**三份验收剧本无需更新**（本卡零业务代码改动）；提交与分支推送按编排师指示执行（**不合并 main**，合并须显式授权）。
- **DB-145 修复段（2026-12-05，同一分支）**：编排师「全部按建议」裁定方案① → 本卡"门禁补证项"的前置障碍（语义检索墙钟基准在 `unitTest` 常态面随机打红）已消除：基准类改显式开关（默认不跑，阈值 500ms / 10k / 50 轮零改动）+ config **V1.16**（新增 `stages.benchmark` = PENDING-MANUAL）+ ADR-018 **V1.14** + selftest **S21**（201→213 断言）。**本卡门禁补证口径** = 同一代码树（本分支含 `006a9039` / `53ec8234` / 本批）单发全仓门禁 GREEN 且报告含 `benchmark PENDING` 行。**✅ 已兑现（2026-12-05 14:26:54）**：`gate-report-20261205-142654.md`（RunLabel `20261205-131243-3913`）→ **ExitCode 0 / PASS=15 / FAIL=0 / SKIP=2 / ERROR=0 / PENDING=6 → GREEN**，`ConfigSha256 66c7ae92…8edd` 逐字一致；`unitTest` PASS（1307s）、`coverage` 92.59%、`mutationTest` 69.34%、`sast` 0、`gateSelfTest` 213 断言 0 失败，报告含 `benchmark | PENDING | PENDING-MANUAL` 行。**三剧本无需更新**（`C-11.2` S4 仅手动命令补开关，业务判定零变更，已提请 PO 确认）。

## 六、追溯矩阵

| 要求 | 来源 | 落点 | 形态 | 验收载体 |
| --- | --- | --- | --- | --- |
| 加密调用路径全覆盖审查 | WBS `:367` | 审查脚本 + 清单 + 报告 §2 | 机器可读 + 人工判定 | 验收标准 1/2 |
| 算法合规测试报告 | WBS `:367` | 报告 §3 + `ComplianceVectorTest` 增补 | 逐算法结论 | 验收标准 3 |
| 唯一入口不可绕过 | ADR-006 §3/§5.4 | 报告 §2 判定 + §4 旁路结论 | 审查结论 | 验收标准 1/4 |
| 密钥零明文 | AGENTS 红线 7 + ADR-015 | 报告 §5（只列 keyRef） | 红线 | 验收标准 6 |
| SM2 向量补齐义务 | `ComplianceVectorTest.java:14-23` 自述 | `ComplianceVectorTest` SM2 段 | 确定性向量 | 验收标准 3 |
| v1 信封回归缺失 | `docs/designs/WBS-2.6.3-hifi.md:93` | `Sm4ServiceV1RegressionTest` | 证据补齐 | 验收标准 3/7 |
| 非国密分类定论 | 等保 §3.4 + 分级规范 + 本卡 §1.2 | 报告 §4 | 分类 + 依据 | 验收标准 4 |
| 零门禁改动（授权变更除外） | AGENTS 红线 3 | 审查脚本独立目录；`coverage.timeoutSeconds` 变更走 ADR-018（申请卡 + ADR-018 V1.13 + config V1.15） | 纪律 | 验收标准 5 |

## 七、执行记录（随实施逐段补记）

- 2026-12-03 冷启动：读 `AGENTS.md` + 最新日志 `docs/logs/Ctds-项目开发日志-26-12-03-1120.md`（DB-144 合并闭环段）→ 复述续点 → 编排师指示"先做功能性包/L1-4 候选面" → 选定 `A:4.3.3`。
- 2026-12-03 立卡段：只读盘点（24 模块 / 10 模块有国密调用 / 5 类非国密事实 / 3 项算法证据缺口 / 本机工具实测无 OpenSSL 与 gmssl）→ 本卡落盘 → 两级设计 V0.9 落盘 → 提交 `b6f6ac0f` + 日志 `f193b113`。
- 2026-12-03 确认段：编排师批复"**全部按建议**" → **Q1~Q5 均采推荐 A**（§三留痕）→ lofi/hifi **V0.9 → V1.0 = 编码契约生效**（版本头 + §7/§9 确认记录）→ 本卡状态与关闭条件①回填 → 台账登记 → 提交。续接 = 测试先行（A1~A4 / B1~B4 失败用例，红相留痕）→ 实现（审查脚本 + 报告 + 走查单）→ 全仓门禁单发 → 4 视角评审。
- 2026-12-03 编码段：测试先行 = `ComplianceVectorTest` SM2 锚点段（A1~A4 + SM3 摘要锚点）+ `Sm4ServiceV1RegressionTest`（B1~B4）→ **红相 6 红**（A2 占位断言 4 失败 + A3/A4 占位公钥 2 异常；SM4 v1 回归 4 例首跑即绿 = 实现已在、无主源码改动，性质为回归固化）→ 运行取实际值回填锚点 → **绿相 16 例全绿 + checkstyle 0** → `common/crypto` 全量 **67 例全绿 + checkstyle 0**（日志 `build-output/w433-red.log` / `-green-targeted.log` / `-crypto-full.log`）→ 审查脚本 `scripts/compliance/crypto-usage-audit.ps1`（只读、三不变量自校验、退出码 2 fail-closed）实跑 **RunId `20261203-133439`：24 模块 / G0=1 G1=9 G2=2 G3=12 / G 161 + P 32 / 明细 193 行** → 报告七章（`docs/reports/`，Q1-A）+ 走查单 5 步 → hifi §1.3（行级口径：全行扫描 + 同行同符号去重）与 §8（Surefire 多类须逗号）**编码段就地补正留痕** → 全仓门禁单发首跑 **RED：仅 coverage 段 2700s 超时（其余 14 段 PASS，coverage 已推进至末模块 evidence-service），非用例失败** → 按门禁红灯流程**单发复跑**（不改配置、不跳段）→ 复跑进程在 compile/lint 通过后、unitTest 段启动时**异常终止（无报告产出、无 unitTest 阶段日志）**，按"两错即清"停止重试；**当前有效门禁证据 = `gate-report-20261203-151659`（RED，唯一 FAIL = coverage 超时）**，不得以"未出报告"推断 GREEN。
- 2026-12-03 门禁复跑段：冷启动复述续点（读 `-1552`）→ 确认无演示负载（8080/8083/8084/5173 未监听、`docker ps` 空）→ 启动方式两次试错：① 前台 `pwsh -File run-gates.ps1` 被工具 idle timeout **取消并杀进程**（日志 0 字节、进程消失 = `-1552`"复跑异常终止"的真因）；② `Win32_Process.Create` 直起 Store 版 `pwsh.exe` → `ReturnValue=9`；③ 改 `cmd.exe /c build-output\run-w433-gates.cmd` 经 WMI 创建 → `ReturnValue=0`，脱离会话存活全程（runner 先从注册表补 PATH/JAVA_HOME）→ **单发一次完整跑完 4768s（21:00:16 → 22:19:44，exit 1）**：gateSelfTest PASS(201 断言/112s) / secretsScan 两段 PASS(3279 文件 0 命中) / structure+devLog(702)+adr(30) PASS / compile 8s PASS / lint 6s PASS / **unitTest 1414s PASS** / 前端三段 PASS / **coverage 2705s TIMED OUT → FAIL** / mutationTest PASS(69.34%, 95/137) / sast PASS(0 findings)；PENDING=5 为既存 toolchain 挂起 → **取证**：coverage 段 318 条类汇总行 Failures/Errors 全 0、超时点 = 末模块 evidence-service 尾部（22:12:43 仍在 `EvidenceWriteIntegrationTest`）、`jacoco:report` 已至 `metering-billing`；与首跑完全同型 → **定性机制性预算不足**，按"两错即清"停止（不跑第三次、不改配置、不跳段）→ 建议走 ADR-018 变更流程延长 coverage 预算（2700→3600s，判定阈值零改动），待编排师裁定 → docs 提交未推送。
- 2026-12-05 DB-145 修复段（本分支）：编排师"全部按建议"裁定方案① → 语义检索基准加显式开关（默认不跑，500ms/10k/50 轮零改动）+ config **V1.16**（`stages.benchmark` PENDING-MANUAL）+ ADR-018 **V1.14** + selftest **S21**（201→213 断言）→ **同一代码树单发全仓门禁 GREEN**（`gate-report-20261205-142654.md`，PASS=15/FAIL=0/SKIP=2/ERROR=0/PENDING=6，`ConfigSha256 66c7ae92…8edd` 逐字一致，coverage 92.59%，报告含 `benchmark PENDING` 行）→ **本卡"门禁补证项"兑现**。详见 `docs/tasks/DB-145-语义检索基准移出常态面-2026-12-05.md`。
- 2026-12-04 门禁变更落地段：编排师裁定 **A**（会话回复 A = 走 ADR-018 变更流程延长 coverage 预算）→ 申请卡 `docs/tasks/WBS-4.3.3-门禁coverage超时预算变更申请-2026-12-03.md` 落盘（证据 8 条 + A/B/C/D 方案对比 + 强度申辩 + 关闭条件映射）→ `gates-config.json` **V1.15**（coverage `timeoutSeconds` 2700→3600 唯一判定相关键位改动 + note + changeLog + version；JSON 解析校验通过）→ ADR-018 **V1.13** + README（检查项版本行 + 超时预算节 + 变更留痕 + 新基线哈希）→ 新 `ConfigSha256 6553fe1b…1923` 外部登记 → selftest 单跑 **201 断言 0 失败**（108s）→ 单发全仓门禁（脱离会话、唯一进程；23:11:24→00:46:05，5681s）→ **GREEN**（PASS=15 / FAIL=0 / SKIP=2 / ERROR=0 / PENDING=5，`gate-report-20261204-004604.md`；coverage overall **92.59%**、core auth 90.77 / crypto 89.74 / did 96.16 / metering-billing 95.18；coverage 实测约 2770s）→ 本卡 §五/§七 与申请卡 §七/§八 回填 → **下一关口 = 4 视角评审**；未推送。

## 八、业务可读交付说明

- **完成了什么功能**（立卡段）：本卡尚未编码；立卡段完成的是"把这件事看清楚"——确认平台目前在国密方面**做对了什么**（所有加密/摘要/签名都走同一个组件，没有第二套实现，代码里没有明文密钥）、**缺什么**（SM2 缺标准测试向量、一项设计点名的回归测试缺失、传输加密等 3 项缺口早已登记但未落地）。
- **如何演示**（编码段完成后）：按走查单逐步核对报告——每条结论都能用一条命令复算，业务验收人不需要懂代码。
- **剧本是否需要更新**：**否**。本卡不改变任何业务行为，12 份既有验收剧本判定零变更；只新增一份"合规验证走查单"。
- **有无注意事项**：本卡**不修**发现的缺口（含 JWT 用非国密算法、传输未加密等），只如实登记并给出承接对象——修不修、什么时候修，需要您另行决定（会涉及架构与部署变更）。
- **完成了什么功能**（编码段）：① 把"哪里在用国密"变成了**可复算的清单**——一条命令扫完 24 个模块，得出 24 条模块判定 + 193 条调用点明细（其中 1 个模块是国密实现本体、9 个在用国密、2 个用了非国密算法、12 个完全不涉及密码运算）；② 补上了两处**算法证据**：SM2 签名有了"固定的核对基准"（防算法被悄悄改坏），SM4 旧版信封有了专门的回归测试；③ 出了**七章合规报告**（每个算法单独给结论）与**5 步走查单**（业务验收人可自己核对报告没注水）。
- **如何演示**（编码段）：照走查单 5 步执行——第 1 步复算模块数与判定计数、第 2 步抽 3 条调用点对源码、第 3 步查 SM2 结论是否写明"自造基准线、非国标示例"、第 4 步复跑算法测试、第 5 步查缺口清单是否条条有承接人。
- **剧本是否需要更新**（编码段）：**否**。本卡零业务代码改动（`src/main` 与前端 `src` 零改动），12 份既有验收剧本判定零变更；业务验收载体 = 本卡新增走查单。
- **编码段注意事项**：① 报告中的"有条件达标"是诚实表述（SM3/SM4 数值为三重实现交叉一致但未与标准原文逐字核对；SM2 为自造回归基准线且跨实现互操作未做），条件与承接对象见报告 §1.1/§6，**不得对外宣称"符合国标示例"**；② 首跑门禁 RED 仅因 coverage 段超时（已跑到最后一个模块，非用例失败），按流程单发复跑，**不以超时推断绿灯**；③ 报告数字与脚本产物（`build-output/`，不入库）同 RunId 同源，复跑数字变化以脚本重算为准。
