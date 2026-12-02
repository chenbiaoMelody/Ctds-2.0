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
| C1 | **载体**：`scripts/e2e/core-chain-e2e.ps1`（PowerShell 5.1/7 兼容、**ASCII-only** 源码，沿 3.8.6/3.9.6 脚本先例）；零新增依赖（.NET 内置 `System.Net.Http.HttpClient` + `ConvertTo-Json`，不含任何第三方包；载体文字勘误见 §7 E-24） |
| C2 | **参数**：`-RunId <string>`（缺省 `E2E{yyyyMMddHHmmss}`，须匹配 `^E2E\d{14}$`）、`-Stage <all|precheck|s1..s8|g1>`（缺省 `all`）、`-BaseUrlFile <path>`（可选，覆盖默认端口映射；仅允许回环目标）、`-KeepGoing`（默认 false = 首错即停）、`-AllowNonLocal`（默认 false；非回环目标须显式放行）、`-ReportDir <path>`（缺省 `build-output/e2e/<RunId>/`） |
| C3 | **身份头**：`X-Ctds-Subject`（主体编号或演示操作者标识）+ `X-Ctds-Roles`（**角色码**逗号分隔，如 `applicant` / `reviewer` / `provider` / `requester` / `admin`；角色经各服务 `ctds.auth.permissions` 映射到权限点——编码段实测口径见 §7 E-15）；每个调用显式声明身份，跨身份步骤必须切换，**禁止一个身份头跑完全程** |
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
| T4.2 | `POST :8084/api/v1/data-products` | `{P}`（`catalog.product`） | `{datasetId, productName:"E2E产品-<RunId>", intro:"E2E 主链路验证产品", productType:"DATASET", pricingModel:"PER_CALL", priceAmount:1.00}`（免费档在出账环节被拒 → 改按次档，见 §7 E-11） | 2xx + `productId` 非空 + `status` 为未上架 |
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
| `build-output/e2e/<RunId>/report-<stage>.md` | Markdown（业务可读） | ① 结论（PASS/FAIL + 八幕判定表，含 PASS/FAIL/SKIP/REG 四列）② 关键编号链（subjectNo→…→evidenceNo）③ 人工节点代执行标注 ④ 跳过项与原因 ⑤ 诚实边界（未覆盖部分） |
| `.../summary-<stage>.json` | JSON（机器可核） | `{runId, startedAt, finishedAt, verdict, stage, stages:[{id,name,ok,steps:[{id,ok,skipped,registered,expected,actual,errorCode,note}]}], identifiers:{...}}` |
| `.../calls-<stage>.jsonl` | JSON Lines | 每行 `{ts, stepId, method, path, status, errorCode, elapsedMs}`（**不含**请求体/响应体/个人信息） |
| `.../state.json` | JSON（编号快照） | 供分幕执行与同 `RunId` 重跑复用（E-6） |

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
   - **加密（L4 唯一入口）**：subject / contract / delivery / connector 须注入 `CTDS_SM4_KEY_FILE`（文件内每行 `keyRef=Base64(16字节)`，keyRef 依次为 `subject-cert-material` / `contract-deal-text` / `delivery-file` / `connector-source-credential`）；
   - **KMS 8081**：`CTDS_KMS_ROOT_KEY` = Base64 编码的 16 字节（缺失即 fail-fast）；DID 签发依赖该服务；
   - **DID**：`CTDS_DID_KMS_BASEURL` + `CTDS_DID_SUBJECT_BASEURL` + **`CTDS_DID_DEMO_SIGNATURE_ENABLED=true`**（默认关闭时 W6 签署走不通，hifi §7 E-2 同源诚实边界）；
   - 主链路必需 base-url：`CTDS_DID_ISSUANCE_BASEURL`（subject→did）、`CTDS_CONNECTOR_SUBJECT_BASEURL`/`CTDS_CONNECTOR_DID_BASEURL`、`CTDS_SPACE_SUBJECT_BASEURL`/`CTDS_SPACE_DID_BASEURL`、`CTDS_CATALOG_SUBJECT_BASEURL`/`CTDS_CATALOG_SPACE_BASEURL`、`CTDS_CONTRACT_SUBJECT_BASEURL`/`CTDS_CONTRACT_CATALOG_BASEURL`/`CTDS_CONTRACT_DID_BASEURL`、`CTDS_DELIVERY_CONTRACT_BASEURL`/`CTDS_DELIVERY_CATALOG_BASEURL`/`CTDS_DELIVERY_CONNECTOR_BASEURL`、`CTDS_EVIDENCE_BASEURL`（各域审计）；
   - delivery 专属：`CTDS_DELIVERY_SOURCE_ROOT` + `CTDS_DELIVERY_STORAGE_ROOT` + `ctds.delivery.files[0]`（`file-id=e2e-sample-01`、**`product-id` = 本次首个产品编号（全新库为 1）**、`path` 相对 source-root 且真实存在、`display-name`）；
   - **metering 专属（E-8）**：`--ctds.metering.source-schema.delivery=ctds_e2e_delivery`、`--ctds.metering.source-schema.contract=ctds_e2e_contract`（缺省指向演示库名，覆盖后才能真正读到本次流水）；
   - **gateway 专属**：`CTDS_GATEWAY_JWT_SECRET`（HS256 密钥，≥32 字节）+ `CTDS_GATEWAY_JWT_ISSUER`（网关 JWT 链启用时的启动前提）；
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
| E-1 | T2.6 连接器读面端点若不存在 | **实测存在**：`GET /api/v1/connectors/{connectorNo}` 返回 200 且 `status=REGISTERED`，无需跳过 |
| E-2 | G1 网关鉴权口径若阻断服务身份头 | **实测见 §9 实跑记录**（gateway 启用 JWT 链，服务身份头被剥离时按跳过登记，不伪造） |
| E-3 | 出站枚举值（产品状态/合约状态/交付结果）与本文文字不同 | **实测口径**：产品 `status/productType/pricingModel` 为**中文显示名**（`已上架` / `数据集` / `按次`）；合约 `status` 为枚举名（`NEGOTIATING`/`PENDING_SIGNATURE`/`PARTIALLY_SIGNED`/`EFFECTIVE`）；交付 `result=SUCCESS` |
| E-4 | 模板创建权限点若与实测不符 | **实测**：注解点 = `contract.template.read`，但应用层 `requireMaintainer` 另要求「操作者已入驻 + 角色含 `admin`」；故 T5.1b 身份 = 供方 `subjectNo` + `X-Ctds-Roles: admin` |
| E-5 | **端口清单勘误**：P1 原文「8080/8082~8090」只有 10 个端口 | KMS **8081 必起**（DID 签发 → KMS 载入密钥对；KMS 缺失则签发停留 PENDING_ISSUE）。实际端口集 = 8080~8090 共 11 个 |
| E-6 | 同 `RunId` 重跑：服务重启后 `@Idempotent` 内存缓存失效，T1.1 返回 `1004B0001` | 实现以 `<ReportDir>/state.json` 复用首次业务编号（仅复用编号，不断言跳过）；报告 note 标注「idempotent replay」 |
| E-7 | T1.6 进度查询缺参数 | **实测**：`GET .../progress` 必须带 `uscc` 查询参数（否则校验失败），脚本按注册 USCC 传入 |
| E-8 | 计量跨库读取 schema | **实测**：`ctds.metering.source-schema.delivery/contract` 默认指向演示库名，起线须覆盖为 `ctds_e2e_delivery` / `ctds_e2e_contract`（§5 补第 3 条注） |
| E-9 | 主体域归属断言口径 | **实测**：`OwnershipGuard` 判定 `operator == subject.applicant`（**注册操作者**，非申请编号）；T1.2~T1.6 身份头必须沿用注册操作者 `E2E-reg-<P/R>-<RunId>`，此后各域（DID/连接器/空间/目录/合约/交付/计量/存证）一律用 `subjectNo` |
| E-10 | 资源登记必填要素（本文 W4 只写 name/type） | **实测必填**：`intro`、`tags`（**必须取自 `SEMANTIC_TAG` 受控词表的词名**）、`declareCategory`（**受控类目树的类目名称**，非 categoryCode）、`declareLevel`（`L1`~`L4`） |
| E-11 | **定价档与出账互斥（设计缺口）** | 免费档产品出账被拒（`1011C0015`「合约不满足出账条件」），W8 出账腿断裂；编码段按最小改动将产品定价改为 **`PER_CALL` + `priceAmount=1.00`**（仍在 FREE/PER_CALL/MONTHLY/REVENUE_SHARE 受控枚举内），请编排师验收时追认。**✅ 2026-12-01 编排师裁定追认**（会话回复原文"1.去人"，按三项裁定的序号对应关系解读为"追认"，如与原意不符请随时纠正） |
| E-12 | 交付存证 `businessNo` 口径 | **实测**：`DELIVERY_CREATED` 的 `businessNo` = **交付编号**（非合约号）；T8.1 改为按 `contractNo` 与 `deliveryNo` 各查一次后合并断言 |
| E-13 | 模板详情版本字段 | **实测**：响应字段为 `currentVersion`（非 `versionNo`），T5.2/T5.3 取该字段 |
| E-14 | P3 `RunId` 形状收紧 | 实现强制 `^E2E\d{14}$`：USCC 构造依赖末 6 位数字，非数字尾段会生成非法 USCC（自定义 RunId 需同形） |
| E-15 | **身份头取值口径（契约文字勘误）** | `X-Ctds-Roles` 传的是**角色码**（`applicant`/`reviewer`/`provider`/`requester`/`admin`），不是权限点；RBAC 为「角色 → 权限点」映射（各服务 `ctds.auth.permissions`，`DefaultAccessControl.hasPermission` 逐角色并集）。§1.2 C3 与 §1.3 身份列已按此改述 |
| E-16 | T2.5 核验身份与设计文字不同 | 设计写 `{P}`，实现用 `E2E-connector-reviewer-<RunId>` + `admin`：连接器域 `connector.review` 仅 `admin` 持有且 `isOperator()` 判 `admin` 角色，运营方代执行语义更准确；**该身份非入驻主体**，后端若增加「核验人须入驻」即需改回 `{P}` |
| E-17 | T4.1 两个受控值读取子调用 | `T4.1-terms`（`GET /tag-vocabularies/SEMANTIC_TAG/terms`）与 `T4.1-categories`（`GET /catalog/categories`）为**读面取受控值**，只在 `calls.jsonl` 留痕；失败时统一以 `T4.1` 记 FAIL 并给出「词表未初始化 / 类目树未初始化 / 服务不可达」指引 |
| E-18 | **编号映射（可核口径）** | 脚本把「对需方重复」展开为后缀步：`T1.7 ≡ T1.1-R ~ T1.6-R`、`T2.3 ≡ T2.1-R ~ T2.2-R`；`summary.json` 以 `T1.x-R` / `T2.x-R` 字面留痕，走查单保留 `T1.7` / `T2.3` 的业务表述 |
| E-19 | P2 越限退出码 | §2 P2 原写「exit 3」，与 C8「前置检查不通过 = 2」冲突；实现统一为 `PrecheckFailed → exit 2`（参数错误仍为 3），本行即两处口径的统一留痕 |
| E-20 | P3~P7 计数口径 | P3~P7 为**登记项**（不测量、不断言），报告以 `REG` 标记且**不计入 PASS 统计**；`summary.json` 每步新增 `skipped` / `registered` 布尔字段，避免与真实断言混淆（原文只写 P4~P7，编码段实跑 P3 亦记 REG，故放宽） |
| E-22 | 报告产物按 stage 分文件 | `report-<stage>.md` / `summary-<stage>.json` / `calls-<stage>.jsonl` / `state.json`（原 §3 未带后缀，分幕执行会互相覆盖证据，编码段修正） |
| E-21 | **既有后端缺陷：全新存储根上的首次 FILE 交付失败** | 实测（2026-12-01，两次干净库复现）：storage 根为空时**第一次** `POST /api/v1/deliveries` 返回 **500 `1009S0003`（交付包生成或读取失败）**，同一幂等键**第二次即成功**；失败时包文件已落盘（`DL*.sm4`），`delivery` 表无记录。**不在本卡修复**（属交付域缺陷，另立卡/债务跟踪）；脚本按 C7 允许对**同一请求最多 1 次**重试，并在 `T6.1` 的 note 中**显式披露首次失败错误码**。**实测窗口（2026-12-01）**：立即重试与 45s 后重试均失败，约 **90s 之后**的调用成功，故重试前休眠 **120s**。**✅ 2026-12-01 编排师裁定另立卡修复**：`docs/tasks/DB-143-交付域首次文件交付失败-2026-12-01.md`（台账 DB-143）；**本卡仍只登记不修**，DB-143 编码段须另行授权。**补正（2026-12-02，DB-143 编码段实证 + 评审修复段）**：触发条件实为「**数据库重建 + 存量存储根**」，非「存储根为空」——包名 = 交付编号、编号来自库内序列表，库重建后序号归零，而上一代残留包仍占住低号段，命中「包已存在即拒」**静默** 500 `1009S0003`；"包已落盘"是上一代残留包（非本次写入）、"约 90 秒"是**重试次数 × 序号推进**的巧合（非时间因子）。**DB-143 已修复**（启动期以存储根最大包序号为下界抬升序列表），`core-chain-e2e.ps1` 的「休眠 120s + 重试一次」补偿同日**移除**（改单次判定：单个残留包场景下重试会让本步在修复回退时仍然 PASS，无可回归信号）；本行原描述保留，以本补正为准，关闭待 DB-143 关闭条件④单次 `-Stage all` 复跑后回填 |
| E-23 | **S5 角色码口径**：需方调用合约面时携带 `provider` 角色码 | 实测：合约域 `ctds.auth.permissions` 只把 `provider`/`admin` 映射到 `contract.deal`，需方不带该角色码即被拒；**角色码 = 权限包，不等于合约参与方**（参与方由 `X-Ctds-Subject` 决定）。报告 §5 已披露，走查单第五幕已说明 |
| E-24 | C1 载体文字勘误 | 原文写「仅 `Invoke-RestMethod` / `Invoke-WebRequest` / `ConvertTo-Json`」，实现使用 .NET 内置 `System.Net.Http.HttpClient`（PowerShell 5.1 的 `Invoke-*` 无法稳定设置超时与二进制读面）；**零第三方依赖的承诺不变**，§1.2 C1 已同步改述 |
| E-25 | **同 RunId 重放 S1 未验证** | 已实测的是分幕 `-Stage s6` 重放（交付仍 1 行，幂等键生效）；`-Stage s1` 重放会在已入驻主体上继续 T1.2~T1.6，行为未经实测，如实登记为已知边界（脚本对 T1.1 的 `1004B0001` 有 `state.json` 复用分支） |

## §8 复用声明与零改动承诺

| 类别 | 复用对象 | 未复用则 |
| --- | --- | --- |
| 判定口径 | 既有 12 份验收剧本的判定与错误码 | 不新造判定 |
| 身份/权限 | `common/auth` 的 `X-Ctds-Subject`/`X-Ctds-Roles`（`X-Ctds-Roles` 传**角色码**，经各服务 `ctds.auth.permissions` 映射为权限点，见 E-15） | 不自建鉴权 |
| 文件源 | delivery 既有 `ctds.delivery.files` 清单机制 | 不新增上传端点 |
| 证照渠道 | `std-adapter` 的 `MockCertificationChannel` 预置规则 | 不新增桩 |
| 报告范式 | `scripts/deploy/*.ps1` 的 PASS/报告落盘范式 | 不自创格式 |
| 门禁 | 维持 `frontendE2E: disabled/PENDING-CI` | **零门禁配置改动** |

**零改动承诺**：`services/*/src/main` 零改动、`frontend/src` 零改动、`gates-config.json` 零改动、既有剧本零改动。

## §9 验证与验收口径

| 项 | 口径 |
| --- | --- |
| 实跑 | ✅ **RunId `E2E20261201190000`**（最终证据集，按 stage 分文件）：专用 E2E 库 10 个 + 11 服务起线；`-Stage all` → **P1/P2 + S1~S5 全 PASS（33 项）**、**T6.1 FAIL（`1009S0003`，E-21 既有缺陷）**；`-Stage s6` / `s7` / `s8` → **全 PASS（2+4+2 项）**；`-Stage g1` → **SKIP（401，E-2）**；累计 **41 PASS / 1 FAIL（缺陷）/ 1 SKIP / 5 REG**。八幕在「all + 分幕」合计口径全 PASS；**单次 `all` 会在 T6.1 中断（缺陷未修，N7 边界）**。**补正（2026-12-02）**：E-21 已由 DB-143 修复，脚本重试补偿已移除（T6.1 改单次判定），上述「单次 all 中断」口径作废；单次 `-Stage all` 全 PASS 的复跑证据待 DB-143 关闭条件④执行后回填 |
| 重复执行 | ✅ 同 `RunId` 重跑 `-Stage s6`：交付返回首次 `DL000002`，`ctds_e2e_delivery.delivery` 仍 **1 行**（无第二套数据）；注册 `1004B0001` 由 `state.json` 承接（E-6）。订购 `requestId`、交付 `X-Idempotency-Key` 均服务端幂等 |
| 分幕执行 | ✅ `-Stage precheck` / `s4` / `s6` / `s8` 均独立执行成功（依赖同 `RunId` 的 `state.json`）；`-Stage s5`~`s7` 亦在同库分幕跑通 |
| 失败可读 | ✅ `-BaseUrlFile` 将 catalog 指向 `127.0.0.1:9999` → `T4.1 FAIL`（`status=0`）+ 指引「catalog service unreachable: check port 8084 and the catalog service log」；`precheck` 缺服务时 `exit 2` 并逐个列出缺失端口 |
| 剧本 | ✅ 既有 12 份**零改动**；新增走查单八幕与脚本 `T*` 编号一一对应 |
| 门禁 | ⚠️ **RED（与基线同型，非本卡引入）**：`PASS=14 / FAIL=1 / SKIP=2 / PENDING=5`，唯一 FAIL = `coverage timed out after 2700s`（2026-11-28 基线同型）；`ConfigSha256 adc3f98b…5cfb` 零漂移；本卡零 Java/前端代码改动 |
| 评审 | 4 视角（子智能体只读）：**PASS-with-findings，0 P1 / 8 P2 / 12 P3**；8 项 P2 全修复或登记（E-15/E-16/E-18 + 脚本 4 处修改 + 走查单 1 处）；**独立复审（2026-12-01 另会话只读）：PASS-with-findings，0 P1 / 3 新 P2 / 15 P3**；3 项新 P2 当场修复（分幕缺编号崩溃 → 前置守卫 + exit 2；`-Stage` 非法值退出码 1 → 3；S5 角色码登记 E-23），P3 中 5 项一并处置（E-24/E-25、§8 权限点残留、T4.2 FREE 残留、证据链补 evidenceNo） |
| 复审后回归 | ✅ 2026-12-01 复审修复后实测：`-Stage bogus` → `exit 3`；新 `RunId` 缺 `state.json` 跑 `-Stage s6` → 可读 FAIL + 报告落盘 + `exit 2`（不再崩溃）；同 `RunId` 备份 state 后 `-Stage s6` → **PASS（T6.1/T6.2 均 PASS，exit 0）**；`-Stage precheck` → `exit 0`；语法 0 错误、源码 **0 个非 ASCII 字节**。**未重跑全新 `all`**（delivery 文件源 `product-id=1` 只对全新库首个产品成立，见 §5），故「单次 all 全链 PASS」仍待全新库环境验证 |

## §10 变更影响声明

- **验收剧本**：既有 12 份**无需更新**（业务判定零变更）；新增串联走查单 1 份（本卡交付物）。
- **台账**：L1-4 首包计数 +1；§1.4 四处断点登记跟踪（承接对象：4.1.2 / 4.2.1 / 后续 catalog 与 contract 测试包）。
- **ADR**：无新增/无修改。
