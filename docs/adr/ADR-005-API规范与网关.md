# ADR-005 API 规范与网关（REST 规范、错误码体系、限流鉴权基线）

| 字段 | 内容 |
| --- | --- |
| 编号 | ADR-005 |
| 状态 | **已批准（2026-09-06，PM+PO 批准方案 A——见 §6 批准签发）** |
| 日期 | 2026-09-06 |
| 关联工作包 | WBS 2.1.5 → 2.4.1/2.4.2/2.4.5（骨架、common-错误码、common-鉴权）；信通院接口约定收敛 std-adapter |

## 1. 背景

10+ 微服务对外/对内接口需要统一规范，否则 AI 并行开发将产生 N 套接口风格（章程 4.3 横切能力收敛原则）。错误码、鉴权、分页等必须先定契约，公共组件（common）才有实现依据。

## 2. 备选方案与业务影响对比

| 维度 | 方案 A：Spring Cloud Gateway（推荐） | 方案 B：APISIX | 方案 C：Nginx + 手写过滤器 |
| --- | --- | --- | --- |
| 与 ADR-001 栈契合 | 同生态，配置即 Java/Spring 风格，AI 生成最稳 | 独立技术栈（Lua/etcd），团队需多学一套 | 看似简单实则逻辑分散难维护 |
| 限流/鉴权插件 | 内置 RequestRateLimiter + GlobalFilter | 插件市场丰富 | 全手写 |
| 运维 | 随应用部署 | 独立进程 | 独立进程 |
| 社区语料 | 最多 | 多（国产开源） | 多但模式老旧 |

## 3. 决策（推荐）

1. **网关**：Spring Cloud Gateway，全平台唯一流量入口；
2. **API 规范（REST + JSON）**：
   - 资源命名：复数名词小写连字符（`/api/v1/data-spaces/{id}/datasets`）；版本在路径（`/api/v1`）；
   - 动作：标准 HTTP 方法语义；非 CRUD 动作用动词子资源（`POST /…/actions/publish`）；
   - 分页：`pageNum`/`pageSize`/`orderBy`，响应含 `total`（由 common-分页组件统一实现，2.4.3）；**数值边界（补充固化 2026-09-06，随 2.4.3 落地）**：pageNum ∈ [1,10000]、pageSize ∈ [1,100]（默认 10）、orderBy 单字段 ≤64 字符（"字段名[,asc|desc]"，持久层须列名白名单映射）；响应字段 = list + total + pageNum/pageSize/totalPages（后三者为派生便利字段）；
   - 时间：ISO-8601 字符串（UTC 存储、东八区展示）；
   - 统一响应结构：`{ "code": "0", "message": "…", "traceId": "…", "data": … }`——**code 为字符串**（"0"=成功，其余为 §3.3 九位错误码；补充澄清 2026-09-06，随 2.4.2 组件落地固化）；对外错误信息不暴露内部实现（章程 4.3）；
   - 幂等：写操作支持 `X-Idempotency-Key` 头（由 common-幂等组件实现，2.4.7）。
3. **错误码体系**：`平台域(2位) + 模块(2位) + 类型(1位字母 C/B/S) + 4位序号`，字符串形式如 `1001C0001`；0/`0000…` 表示成功；具体编码表随 common-错误码组件（2.4.2）建立并全平台唯一；
4. **鉴权基线**：JWT（SM2 签名可选增强）+ RBAC，网关统一校验、服务内部只认网关注入的上下文头（common-鉴权，2.4.5）；
5. **限流基线**：网关层按"主体 + 接口"令牌桶限流，阈值配置化；计量类接口另设配额校验。
6. **日志与审计契约（补充固化 2026-09-06，随 2.4.4 组件落地）**：结构化日志采用 Spring Boot 内置 logstash 格式（`logging.structured.format.console/file: logstash`，底层依赖 logstash-logback-encoder 8.1，经依赖审批并登记于 `docs/dependencies.md`）；JSON 行含 `@timestamp/level/thread/logger/message` 与 MDC 字段（`traceId`/`errorCode`/`module`，有值才出现），traceId 键沿用 `ApiResult.TRACE_MDC_KEY` 单一来源；审计事件接口 `AuditRecorder.record(event)` 铁律"绝不抛错、绝不阻塞"，事件落 `logs/audit-YYYY-MM-DD.jsonl` 按天滚动（字段：eventId/eventTime/service/actor/action/targetType/targetId/outcome/detail/traceId；outcome ∈ SUCCESS/DENIED/FAILURE），队列满丢弃计数告警、文件 IO 故障限频告警，均不影响业务；审计明细禁止含密码/令牌/个人信息，键 ≤20、每值 ≤512 字符超值限截断并加 `…[truncated]` 标记、键数超限保留前 20 并加 `_truncated` 标记；Web 环境由 LogContextCleanupFilter 在请求结束时清除本组件 MDC 键（防线程池复用泄漏，不受审计开关约束）；AI 调用日志仅表结构预留（`deploy/sql/ai-call-log.sql`，V1.5 由 WBS 3.10.3 填充）。设计定稿见 `docs/designs/WBS-2.4.4-hifi.md`（PO 已确认）。
7. **鉴权契约（补充固化 2026-09-07，随 2.4.5 组件落地）**：身份上下文头默认 `X-Ctds-Subject`（身份主体，≤128 字符）、`X-Ctds-Roles`（角色逗号分隔，合计 ≤512 字符、>32 项取前 32；超限整头作废按未认证处理），键名经 `ctds.auth.header.*` 可配置；**信任边界**：内部服务只认网关注入的上下文头，网关组件对入站同名头无条件剥离、JWT 认证通过后按 claim 注入（`sub` 与 `roles`，角色 claim 名可配置）；错误口径：未认证 = `1000C0002` → HTTP 401 文案"认证失败或身份已失效"，无权限 = `1000C0005` → HTTP 403 文案"无权限执行该操作"（C 型码，HTTP 精确映射由 common-auth 的 AuthAdvice/网关入口点完成，GlobalExceptionHandler 默认映射不变）；RBAC 模式 A：请求头带角色、服务按"角色→权限"对照表判断，V1.0 对照表来源 `ctds.auth.permissions.<角色>`（配置文件），3.9.2 以覆盖 `RolePermissionMapper` Bean 无缝换库表；配置前缀 `ctds.auth`（服务侧开关、审计联动、网关侧 `gateway.enabled`/`jwt.secret|jwk-set-uri`/`jwt.issuer`/`gateway.permit-paths`，密钥只进配置中心/KMS 禁止入库）；JWT 校验采用 Spring Security Resource Server（依赖以 optional 引入登记于 `docs/dependencies.md`；只校验不签发，签发归属待 3.9.1 澄清），校验细则=签名+exp/nbf（60 秒时钟偏移）+可选 iss，失败对外一律 401 不暴露内部原因（原因仅进审计 `auth.verify` FAILURE）；审计联动：RBAC 拒绝记 `rbac.check` DENIED（actor=身份）、网关校验失败记 `auth.verify` FAILURE（detail 仅 reason 枚举），沿第 6 项禁令牌/个人信息约束。设计定稿见 `docs/designs/WBS-2.4.5-hifi.md`（PO 已确认 2026-09-07）。

**补记（2026-11-28，随 DB-137，架构变更留痕）**：AI 调用审计表 `ai_call_log.actor VARCHAR(64)` 语义裁定为**主体编号**（平台主体编号 / 内部服务标识），不承载身份上下文头 `X-Ctds-Subject` 原文（其口径 ≤128）。V1.5 落库实现写入 actor 时须取主体编号；如需身份头原文溯源，另行扩展列或建映射表，不得将 >64 字符值写入本列。`actor` 列宽 64 与身份头 128 的对齐决议（是否扩列 / 是否建映射）归 C-8.4 / C-11.5 V1.5 落库卡立项时评估。依据：`docs/designs/WBS-3.10.3-hifi.md` §9 E-03、`docs/tasks/DB-137-AI审计字段边界与落库安全约束治理-2026-11-28.md` §三（B案裁定）、台账裁决记录 2026-11-28。

**补记（2026-11-29，随 WBS-3.10.5，架构变更留痕）**：`actor` 列宽 64 与身份头 128 的对齐决议裁定为**维持 VARCHAR(64) 不扩列、不建映射表**——actor 语义 = 主体编号（口径远短于 64），落库写入器按 ≤64 校验拒写（超长入列将拒写计数而非截断入库）；身份头 `X-Ctds-Subject` 原文溯源如未来有需求，另走变更流程扩列。依据：`docs/tasks/WBS-3.10.5-AI调用日志落库-2026-11-29.md` §三（Q2 裁定）、规格 `docs/specs/C-11.5A-AI调用日志落库.md` V1.0、台账裁决记录 2026-11-29。

**补记（2026-11-30，随 WBS-3.10.5 验收前评审修复，架构变更留痕）**：§3 第 6 项所述"AI 调用日志仅表结构预留（`deploy/sql/ai-call-log.sql`，V1.5 由 WBS 3.10.3 填充）"已被 WBS-3.10.5 落地覆盖——`ai_call_log` 由归属服务 **evidence-service** 的 Flyway **V7** 启用（全仓唯一建表入口，14 列结构零变更），写入器 `JdbcAiCallLogRecorder` 默认关闭、显式开启后写库；§3 第 6 项保留为历史口径，归属服务与迁移实施以本补记为准。依据：规格 `docs/specs/C-11.5A-AI调用日志落库.md` V1.0、任务卡 §三 Q1、门禁报告 `scripts/gates/reports/gate-report-20261130-172919.md`。

## 4. 理由与业务影响说明

**理由**：与 ADR-001 同生态的网关使配置对 AI 生成最友好、团队零额外学习面；接口规范与错误码体系必须先于所有服务冻结，否则 AI 并行开发会产生 N 套风格、common 组件（错误码/分页/鉴权）无从建起——这是"先立契约、后写代码"的最小前置。

- **成本/工期**：全部为既有工作包内容，无新增；
- **风险**：接口规范一旦冻结，变更走 ADR 流程——前期把规范定细可避免后续大量返工；
- **影响范围**：全部服务的接口层与网关；前端与连接器 SDK 均按本规范对接。

## 5. 可替换性评估（D-3）

REST/JSON 为最通用接口形态，网关替换（如 APISIX）只影响部署拓扑不影响契约；错误码与响应结构为自定契约，跨栈通用。风险等级：低。


## 6. 批准签发

| 角色 | 结论 | 日期 | 签名 |
| --- | --- | --- | --- |
| pm+po | 批准方案A | 2026:09:06:14:10| melody-C |