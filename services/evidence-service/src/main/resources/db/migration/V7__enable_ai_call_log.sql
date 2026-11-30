-- =============================================================================
-- AI 调用日志表启用迁移（WBS-3.10.5 / 规格 C-11.5A；编排师 2026-11-29 立项裁定 Q1~Q4 均 A）
-- 结构 = deploy/sql/ai-call-log.sql 定稿逐字拷贝（14 列 + 2 索引，零结构变更，列宽契约锁定于
-- common/guardrail AiCallLogDdlReserveTest）；本迁移为全仓唯一 ai_call_log 建表入口。
-- 隐私口径：仅元数据，禁止 prompt / 响应原文 / 密钥 / 个人信息（数据分级 CAT-01 / L2）。
-- 六项义务见 common/guardrail AiCallLogRecorder Javadoc（hifi §9 E-03 / DB-137）。
-- =============================================================================

CREATE TABLE IF NOT EXISTS ai_call_log (
    id                BIGINT       NOT NULL AUTO_INCREMENT COMMENT '主键',
    trace_id          VARCHAR(64)  NOT NULL DEFAULT '-'    COMMENT '链路追踪 ID（与平台 traceId 同源）',
    feature           VARCHAR(64)  NOT NULL DEFAULT '-'    COMMENT '业务用途（如 corpus_summary）',
    actor             VARCHAR(64)  NOT NULL DEFAULT '-'    COMMENT '调用主体',
    provider          VARCHAR(64)  NOT NULL DEFAULT '-'    COMMENT '模型服务商',
    model             VARCHAR(128) NOT NULL DEFAULT '-'    COMMENT '模型标识',
    prompt_tokens     INT          NOT NULL DEFAULT 0      COMMENT '输入 token 数',
    completion_tokens INT          NOT NULL DEFAULT 0      COMMENT '输出 token 数',
    latency_ms        INT          NULL                    COMMENT '耗时毫秒',
    outcome           VARCHAR(16)  NOT NULL                COMMENT '结果：SUCCESS / DENIED / FAILURE',
    error_code        VARCHAR(16)  NULL                    COMMENT '失败时的平台错误码（V1.5 映射）',
    guardrail_verdict VARCHAR(16)  NULL                    COMMENT '护栏判定：ALLOW / DENY',
    guardrail_reason  VARCHAR(64)  NULL                    COMMENT '护栏可读原因码',
    created_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间（V1.5 建表/连接须统一 UTC 会话时区）',
    PRIMARY KEY (id),
    KEY idx_ai_call_log_trace (trace_id),
    KEY idx_ai_call_log_created (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='AI 调用审计日志（V1.5 启用）';
