# WBS-4.1.1 高保真设计：核心链路 E2E 编排（V1.0 · 编码契约）

> 状态：**V1.0 = 编码契约（✅ 2026-12-01 编排师会话回复"全部按建议确认" = Q1~Q8 采建议口径 A + D1 不拆分，即时生效）**。实现与本文件不一致 = 打回项。前置检查发现的实现差异按 §7 E-勘误位回填，不得私自补需求。
> 依据：任务卡 `docs/tasks/WBS-4.1.1-核心链路E2E编排-2026-11-30.md`；零新增业务行为，判定全部来自既有已批准规格与剧本（映射见共 §1.1）。

## §1 编排脚本契约

### 1.1 八幕 → 既有剧本承载（判定来源）

| 幕 | 脚本步骤 | 判定来源（既有剧本幕） |
| --- | --- | --- |
| S1 入驻 | T1.1~T1.7 | C-1.1 S1 |
| S2 接入 | T2.1~T2.6 | C-1.2 S1 / C-6.2 S1 |
| S3 空间 | T3.1~T3.2 | C-2.1 S1/S2 |
| S4 上架 | T4.1~T4.3 | C-3.1 S1 / C-3.3 S1/S2 |
| S5 订购与合约 | T5.1~T5.7 | C-7.1 S2 / C-4.1 S1 / C-4.2 S1/S2 / C-4.3 S1 |
| S6 交付 | T6.1~T6.2 | C-5.1 S1 |
| S7 计量与出账 | T7.1~T7.4 | C-7.2 S1/S2 |
| S8 审计核验 | T8.1~T8.2 | C-8.1 S1/S2 |
| G1 网关取货（可选） | TG1.1 | C-4.3 S2 / C-5.1 S1 |

### 1.2 通用契约（C1~C9）

| 编号 | 契约 |
| --- | --- |
| C1 | **载体**：`scripts/e2e/core-chain-e2e.ps1`（PowerShell 5.1/7 兼容、**ASCII-only** 源码，沿 3.8.6/3.9.6 脚本先例）；零新增依赖（仅 `Invoke-RestMethod` / `Invoke-WebRequest` / `ConvertTo-Json`） |
| C2 | **参数**：`-RunId <string>`（缺省 `E2E{yyyyMMddHHmmss}`）、`-Stage <all|precheck|s1..s8|g1>`（缺省 `all`）、`-BaseUrlFile <path>`（可选，覆盖默认端口映射）、`-KeepGoing`（默认 false = 首错即停）、`-ReportDir <path>`（缺省 `build-output/e2e/<RunId>/`） |
| C3 | **身份头**：`X-Ctds-Subject`（主体编号或演示操作者标识）+ `X-Ctds-Roles`（**权限点**逗号分隔，如 `subject.review`）；每个调用显式声明身份，跨身份步骤必须切换，**禁止一个身份头跑完全程** |
| C4 | **断言**：每步至少 1 条"期望值 vs 实际值"断言（HTTP 状态 + 业务字段/错误码）；禁止只断言 HTTP 200 |
| C5 | **失败处置**：首错即停（`-KeepGoing` 除外）；产出失败步号 + 期望 + 实际 + 错误码 + 排查指引（不打印完整响应体，不落个人信息） |
| C6 | **幂等与重复执行**：注册 USCC、订单 `requestId`、交付 `X-Idempotency-Key` 均以 `RunId` 派生；同 `RunId` 重跑返回首次结果（不产生第二套数据），不同 `RunId` 创建新数据 |
| C7 | **超时**：单调用 15s；服务不可达立即 FAIL（不重试同一请求超过 1 次，避免制造重复业务） |
| C8 | **退出码**：0 = 全 PASS；1 = 有 FAIL；2 = 前置检查不通过；3 = 参数错误 |
| C9 | **安全边界**：脚本不含真实密钥/生产数据；身份证号按**脱敏**记录（仅末 4 位）；`calls.jsonl` 不记录请求体原文（仅方法/路径/状态/错误码/耗时） |

### 1.3 步骤表

> 端口：subject 8080 / did 8082 / space 8083 / catalog 8084 / contract 8085 / gateway 8086 / delivery 8087 / connector 8088 / metering-billing 8089 / evidence 8090。请求字段为**最小必填集**，未列字段一律不传（最小实现）。

#### S1 入驻（两个主体：供方 P / 需方 R）

| 步 | 调用 | 身份头（roles） | 请求要点 | 断言（期望） |
| --- | --- | --- | --- | --- |
| T1.1 | `POST :8080/api/v1/subject/registrations` | `E2E-reg-<RunId>`（`subject.register`） | `{subjectName:"E2E供方-<RunId>", uscc:<构造>, subjectType:"ENTERPRISE", regAddress:"演示注册地址", contactName:"演示联系人", contactPhone:"13800000000", adminAccount:"e2e-admin"}` | 2xx + `subjectNo` 非空 |
| T1.2 | `POST .../registrations/{subjectNo}/certification/license`（multipart `file`） | `{subjectNo}`（`subject.certify`） | 文件名含 **`A1`** 的 1×1 PNG（mock 渠道识别规则）；`upload-allowed-extensions: jpg,jpeg,png` | 2xx + 回填要素（企业名称/USCC/法人/地址）非空 |
| T1.3 | `POST .../license/confirmation` | `{subjectNo}`（`subject.certify`） | 四要素**取 T1.2 回填值原样提交**（禁止硬编码，避免 mock 预置值不一致 → `1004B0003`） | 2xx + 核对通过 |
| T1.4 | `POST .../legal-person-verifications` | `{subjectNo}`（`subject.certify`） | `{legalPersonName: T1.2 回填法人, legalPersonIdNo: 18 位、尾号非 8}`（mock 规则：尾号 8 判失败） | 2xx + 核验通过 |
| T1.5 | `POST .../review/approval`（空体） | `E2E-reviewer-<RunId>`（`subject.review`）**[人工节点代执行，报告标注]** | — | 2xx + `status=ADMITTED` |
| T1.6 | `GET .../registrations/{subjectNo}/progress` | `{subjectNo}`（`subject.read`） | — | `status=ADMITTED`（进度节点齐备） |
| T1.7 | 对需方重复 T1.1~T1.6 | 同上 | `subjectName:"E2E需方-<RunId>"`，USCC 与供方不同 | 同上 |

#### S2 接入（DID + 连接器）

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| T2.1 | `GET :8082/api/v1/did/records?subjectNo={P}` | `E2E-operator-<RunId>`（`did.admin`） | — | 有记录则取 `did`；无记录 → T2.1b |
| T2.1b | `POST :8082/api/v1/did/issuances` | 无鉴权（内部面） | `{subjectNo}` | `did` 非空且 `status=ACTIVE`（`PENDING_ISSUE` → 等待 3s 重查 1 次，仍非 ACTIVE 则 FAIL 并提示 KMS） |
| T2.2 | `GET :8082/api/v1/did/{did}` | 无鉴权 | — | 2xx + 状态有效（ACTIVE） |
| T2.3 | 对需方重复 T2.1~T2.2 | 同上 | — | 双方 `did` 齐备（签署需要） |
| T2.4 | `POST :8088/api/v1/connectors/registrations` | `{P}`（`connector.register`） | `{connectorName:"E2E连接器-<RunId>", connectorType:"STANDARD", connectorVersion:"1.0.0"}` | 2xx + `applicationNo` 匹配 `^CA\d{6}$` |
| T2.5 | `POST .../registrations/{applicationNo}/verification`（空体） | `{P}`（`connector.review`）**[核验人代运营，报告标注]** | — | 2xx + `verified=true` + `connectorNo` 匹配 `^CN\d{6}$` + `binding.did`=P 的 DID |
| T2.6 | `GET .../connectors/{connectorNo}`（读面复核，若端点存在） | `{P}`（`connector.read`） | — | 终态为已核验（若该端点不存在，按 §7 E-1 登记并跳过） |

#### S3 空间

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| T3.1 | `POST :8083/api/v1/data-spaces` | `{P}`（无 `@RequirePermission`，**必须 owner**） | `{name:"E2E空间-<RunId>", sceneType:"OTHER", accessMode:"INVITE", visibility:"PRIVATE"}` | 2xx + `id` 非空 + `status=CREATED` |
| T3.2 | `POST :8083/api/v1/data-spaces/{id}/enablement`（空体） | `{P}` | — | 2xx + `status=ACTIVE` |

#### S4 上架

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| T4.1 | `POST :8084/api/v1/data-spaces/{spaceId}/datasets` | `{P}`（`dataset.register`） | `{name:"E2E资源-<RunId>", type:"DATASET"}` | 2xx + `id`（datasetId）非空 |
| T4.2 | `POST :8084/api/v1/data-products` | `{P}`（`catalog.product`） | `{datasetId, productName:"E2E产品-<RunId>", intro:"E2E 主链路验证产品", productType:"DATASET", pricingModel:"FREE"}`（免费档**不得**带 `priceAmount`） | 2xx + `productId` 非空 + `status` 为未上架 |
| T4.3 | `POST :8084/api/v1/data-products/{productId}/publish`（空体） | `{P}`（`catalog.product`） | — | 2xx + 状态为已上架（枚举值以出站实测为准，`LISTED`） |

#### S5 订购与合约

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| T5.1 | `GET :8085/api/v1/contract-templates` | `{R}`（`contract.template.read`） | — | 取一条 ENABLED 模板（`templateNo` + 当前 `versionNo`）；**列表为空 → T5.1b 创建** |
| T5.1b | `POST :8085/api/v1/contract-templates` | `E2E-operator-<RunId>`（`contract.template.read`，实测 OpsController 挂该点） | `{name:"E2E授权模板-<RunId>", type:"PUBLIC_DATA_AUTHORIZATION", clauseFramework:{slots:[10 个键：公共 7 + 类型必填 2 + 类型可选 1，逐项 {key,name,required,guide}]}}`（键集固定：`subject_matter/scope/term/purpose_and_restrictions/security_confidentiality/liability/dispute_resolution/data_format_delivery/data_update_obligation/data_quality_commitment`） | 201 + `templateNo` + `versionNo=1` |
| T5.2 | `GET /contract-templates/{templateNo}` | `{R}`（`contract.template.read`） | — | 取当前版本号与必填槽位清单（作为 T5.3 的 slots 键来源） |
| T5.3 | `POST :8085/api/v1/orders` | `{R}`（`contract.deal`） | `{requestId:"<RunId>-order", productId, templateNo, templateVersionNo, clauseValues:{slots:{每个必填键:"演示约定值"}, strategy:{quota:{enabled:true,maxCount:10}, term:{enabled:true,startDate,endDate}, purpose:{enabled:false}, territory:{enabled:false}, noRedistribution:{enabled:false}}}}` | 201 + `orderNo` + `contractNo` + `contractStatus` |
| T5.4 | `POST /contracts/{contractNo}/confirmations`（空体） | `{P}`（`contract.deal`） | — | 2xx + 供方确认位 true |
| T5.5 | 同 T5.4 | `{R}`（`contract.deal`） | — | 2xx + 双方确认齐备 |
| T5.6 | `POST /contracts/{contractNo}/signatures` | `{P}`（`contract.deal`） | `{did: P 的 DID}` | 201 + `partyRole` 为供方 |
| T5.7 | 同 T5.6 | `{R}`（`contract.deal`） | `{did: R 的 DID}` | 2xx + 状态已生效 + `effectiveAt` 非空 |

#### S6 交付

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| T6.1 | `POST :8087/api/v1/deliveries` + 头 `X-Idempotency-Key: <RunId>-delivery` | `{R}`（`delivery.request`） | `{contractNo, deliveryType:"FILE", fileId:"e2e-sample-01"}`（fileId 来自起线配置清单，见 §2 P4） | 2xx + `deliveryNo` + `result=SUCCESS` |
| T6.2 | `GET /deliveries/{deliveryNo}/package` | `{R}`（`delivery.package.download`） | — | 200 + 响应头 `X-Ctds-Sm3` 非空 + 字节长度 >0 |

#### S7 计量与出账

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| T7.1 | `POST :8089/api/v1/metering/collect`（空体） | `E2E-operator-<RunId>`（`metering.governance`） | — | 2xx + `collectedTotal ≥ 1` |
| T7.2 | `GET /metering/contracts/{contractNo}/flows` | `{R}`（`metering.read`） | — | `items` 非空且含本次交付流水 |
| T7.3 | `POST :8089/api/v1/billing/bills` | `E2E-operator-<RunId>`（`billing.governance`） | `{contractNo, period:"<yyyy-MM>"}` | 201 + `billNo` + `status=ISSUED` + 明细引用 T7.2 的流水 |
| T7.4 | `POST /billing/bills/{billNo}/confirm`（空体） | `E2E-operator-<RunId>`（`billing.governance`） | — | 2xx + `status=CONFIRMED` |

#### S8 审计核验

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| T8.1 | `GET :8090/api/v1/evidence/records?businessNo={contractNo}` | `E2E-auditor-<RunId>`（`evidence.governance`） | 分页取首页，足够覆盖两条 | 记录含 `CONTRACT/CONTRACT_EFFECTIVE` 与 `DELIVERY/DELIVERY_CREATED` 各 ≥1 条（**自动埋点，脚本不写存证**） |
| T8.2 | `POST /evidence/records/{evidenceNo}/verify`（空体） | 同上（`evidence.governance`） | 对 T8.1 命中的记录逐条 | 每条 `conclusion=PASS`；`NOT_ON_CHAIN`/`MISMATCH` 如实 FAIL（报告标注"链未接通/摘要不一致"，不伪造） |

#### G1 网关取货（可选分支）

| 步 | 调用 | 身份头 | 请求要点 | 断言 |
| --- | --- | --- | --- | --- |
| TG1.1 | `GET :8086/api/v1/data-products/{productId}` | `X-Ctds-Subject={R}` + `X-Ctds-Contract-No={contractNo}` + 可选 `X-Ctds-Purpose` | 见 C-5.1/网关契约 | 200 且返回产品要素；4xx/5xx 按错误码判定并在报告标注（网关鉴权口径若阻断，按 P6 登记跳过，**不伪造**） |

## §2 前置检查（P1~P7，`-Stage precheck` 可单独执行）

| 编号 | 检查 | 判定与处置 |
| --- | --- | --- |
| P1 | **11 服务端口探活**（8080/8082~8090） | 逐端口尝试连接；缺一即 **exit 2**，输出缺失服务与端口（脚本不代起服务） |
| P2 | **身份头自检** | `X-Ctds-Subject` ≤128、`X-Ctds-Roles` ≤512/≤32 项；超限即 exit 3 |
| P3 | **RunId 形状** | 匹配 `^E2E\d{14}$`（或用户自定义但须唯一）；不合法 exit 3 |
| P4 | **交付文件源清单**（S6 前探针） | 起线必须已配置 `ctds.delivery.source-root` 与 `ctds.delivery.files`（含 `fileId=e2e-sample-01`，指向 `source-root` 内真实文件）；探针 = 直接执行 S6-T6.1，失败报文按"请检查 files 清单/source-root"指引输出 |
| P5 | **模板就绪**（S5 前） | T5.1 空列表即走 T5.1b 创建（幂等键 = 操作者 + 类型 + 归一化名称，同 RunId 重跑不新增） |
| P6 | **网关通道**（仅 G1） | TG1.1 返回 401/403 时判定"网关鉴权门未按服务身份头放行"，报告标注跳过并登记 §7 E-2；不重试、不伪造 |
| P7 | **演示库零污染核对** | 报告列出本次全部业务编号（subjectNo/spaceId/productId/contractNo/deliveryNo/billNo）；执行后人工核对演示库无 `E2E` 前缀数据 |

## §3 报告与留痕契约

| 产物 | 格式 | 内容 |
| --- | --- | --- |
| `build-output/e2e/<RunId>/report.md` | Markdown（业务可读） | ① 结论（PASS/FAIL + 八幕判定表）② 关键编号链（subjectNo→…→evidenceNo）③ 人工节点代执行标注 ④ 跳过项与原因 ⑤ 诚实边界（未覆盖部分） |
| `.../summary.json` | JSON（机器可核） | `{runId, startedAt, finishedAt, verdict, stages:[{id,name,ok,steps:[{id,ok,expected,actual,errorCode,elapsedMs}]}]}` |
| `.../calls.jsonl` | JSON Lines | 每行 `{ts, stepId, method, path, status, errorCode, elapsedMs}`（**不含**请求体/响应体/个人信息） |

## §4 数据口径（RunId 与构造规则）

- `RunId = E2E` + `yyyyMMddHHmmss`（17 字符；业务名称一律含该前缀，便于识别与核对）；
- USCC 构造（满足 `^[0-9A-HJ-NPQRTUWXY]{2}\d{6}[0-9A-HJ-NPQRTUWXY]{10}$`，不校验校验位）：供方 = `91` + `110000` + `E2EP` + `RunId 末 6 位`；需方 = `91` + `110000` + `E2ER` + 同 6 位（两主体互异）；
- 身份证号：18 位、尾号取非 `8`（mock 渠道规则），落盘脱敏为 `******` + 末 4 位；
- **不可删面**：审计事件与存证记录结构性不可删除——本卡只登记、不清理；E2E 专用库整体可由执行者按登记核对后处置（脚本不提供自动删库）。

## §5 起线命令清单（执行者按此准备环境；脚本不代起服务）

1. **停演示链**（释默认端口）；
2. **建专用库**（11 个，`ctds_e2e_*`）：由各服务 Flyway 首次启动自动建表（`spring.flyway` 已启用）；
3. **逐服务起线**（`mvn spring-boot:run -Dspring-boot.run.profiles=mysql`，或交付态 jar + `--spring.profiles.active=mysql`），每服务注入：
   - 本库 `CTDS_DB_URL/USERNAME/PASSWORD`（指向 `ctds_e2e_*`）；
   - 主链路必需 base-url：`CTDS_DID_ISSUANCE_BASEURL`（subject→did）、`CTDS_CONNECTOR_SUBJECT_BASEURL`/`CTDS_CONNECTOR_DID_BASEURL`、`CTDS_SPACE_SUBJECT_BASEURL`/`CTDS_SPACE_DID_BASEURL`、`CTDS_CATALOG_SUBJECT_BASEURL`/`CTDS_CATALOG_SPACE_BASEURL`、`CTDS_CONTRACT_SUBJECT_BASEURL`/`CTDS_CONTRACT_CATALOG_BASEURL`/`CTDS_CONTRACT_DID_BASEURL`、`CTDS_DELIVERY_CONTRACT_BASEURL`/`CTDS_DELIVERY_CATALOG_BASEURL`/`CTDS_DELIVERY_CONNECTOR_BASEURL`、`CTDS_EVIDENCE_BASEURL`（各域审计）；
   - delivery 专属：`CTDS_DELIVERY_SOURCE_ROOT` + `ctds.delivery.files`（固定 `fileId=e2e-sample-01`，path 相对 source-root，需真实存在）；
   - 审计/存证：evidence 先行完成 Flyway（V1~V7）再起其余服务（RBAC seed 依赖 V3）；
4. **起线核对**：11 端口探活 + evidence `/api/v1/evidence/records` 治理档可读（鉴权映射按 runbook §3.1 口径）；
5. 执行脚本：`pwsh -File scripts/e2e/core-chain-e2e.ps1 -RunId E2E<时间戳>`。

> 命令清单为**操作指引**，不是自动化脚本；起线失败按服务报错码排查（base-url 缺失 = 资格门 fail-closed，非放行）。

## §6 串联走查单契约

`docs/manuals/WBS-4.1.1-核心链路E2E串联-走查单.md`，八幕固定结构：

| 节 | 内容 |
| --- | --- |
| 幕头 | 幕号 / 业务目标一句话 / 对应既有剧本（链接） / 预计耗时 |
| 操作 | 人工可执行的页面路径或脚本命令（`⚙ 自动` 标注技术侧步骤） |
| 判定 | 业务可见的"看到什么算通过"（编号 + 关键字段 + 错误码） |
| 异常 | 常见失败与处置（对应既有剧本的边界口径） |
| 交接 | 下一幕所需编号（subjectNo → spaceId → productId → contractNo → billNo） |

约束：**不改既有 12 份剧本**；走查单只引用不复述其判定细节；八幕步骤编号必须与脚本 `T*` 编号一一对应（可核）。

## §7 断点、勘误位与登记项

| 编号 | 事项 | 处置 |
| --- | --- | --- |
| E-0 | **三处链路断点**（策略绑定无端点 / 交付完成无端点 / 网关交付面单路由）与**计量采集源限制** | 按 §1 以现有能力承载；写入台账跟踪，本卡不修 |
| E-1 | T2.6 连接器读面端点若不存在 | 编码段回填本行，跳过该步（不影响主链断言） |
| E-2 | G1 网关鉴权口径若阻断服务身份头 | 编码段回填实际状态与错误码，报告标注"跳过（网关通道未开放服务身份头）" |
| E-3 | 出站枚举值（产品状态/合约状态/交付结果）与本文文字不同 | 以实测出站值为准回填本行，断言口径不变 |
| E-4 | 模板创建权限点若与实测不符 | 以实测 `@RequirePermission` 为准回填，仅影响 T5.1b |

## §8 复用声明与零改动承诺

| 类别 | 复用对象 | 未复用则 |
| --- | --- | --- |
| 判定口径 | 既有 12 份验收剧本的判定与错误码 | 不新造判定 |
| 身份/权限 | `common/auth` 的 `X-Ctds-Subject`/`X-Ctds-Roles`（权限点直传） | 不自建鉴权 |
| 文件源 | delivery 既有 `ctds.delivery.files` 清单机制 | 不新增上传端点 |
| 证照渠道 | `std-adapter` 的 `MockCertificationChannel` 预置规则 | 不新增桩 |
| 报告范式 | `scripts/deploy/*.ps1` 的 PASS/报告落盘范式 | 不自创格式 |
| 门禁 | 维持 `frontendE2E: disabled/PENDING-CI` | **零门禁配置改动** |

**零改动承诺**：`services/*/src/main` 零改动、`frontend/src` 零改动、`gates-config.json` 零改动、既有剧本零改动。

## §9 验证与验收口径

| 项 | 口径 |
| --- | --- |
| 实跑 | 专用 E2E 库 + 11 服务起线；`-Stage all` 一次（含 G1 或如实跳过）；`report.md` 八幕全 PASS 或按 §7 登记跳过 |
| 重复执行 | 同一 `RunId` 重跑：注册/订单/交付均返回首次结果（不新增第二套业务数据） |
| 分幕执行 | `-Stage precheck` / `-Stage s1` 可独立运行（用于排障） |
| 失败可读 | 人为制造一次失败（如停 did 服务）→ 报告定位到 T2.x 并给出服务名与排查指引 |
| 剧本 | 既有 12 份零改动；新增走查单八幕与脚本步骤一一对应 |
| 门禁 | 全仓 `run-gates.ps1` GREEN（脚本不入门禁，结果不得劣化于基线） |
| 评审 | 4 视角 + 独立复审 PASS（零未处置 P1/P2） |

## §10 变更影响声明

- **验收剧本**：既有 12 份**无需更新**（业务判定零变更）；新增串联走查单 1 份（本卡交付物）。
- **台账**：L1-4 首包计数 +1；§1.4 四处断点登记跟踪（承接对象：4.1.2 / 4.2.1 / 后续 catalog 与 contract 测试包）。
- **ADR**：无新增/无修改。
