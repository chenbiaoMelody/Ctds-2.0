package com.ctds.common.guardrail.audit;

/**
 * B2 AI 调用审计记录器契约：仅元数据；实现须自行保证线程安全。
 * 实现铁律沿 ADR-005 §3-6：绝不抛错、绝不阻塞；V1.0 默认 NOOP，不落库、不写文件；
 * 异常语义以 hifi §6 / E-04 为准。
 *
 * <p>V1.5 落库实现六项义务（hifi §9 E-03 / DB-137；条款由 AiCallLogDdlReserveTest
 * 锁定，删改任一条款测试转红）：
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
@FunctionalInterface
public interface AiCallLogRecorder {

    AiCallLogRecorder NOOP = log -> {
    };

    void record(AiCallLog log);
}