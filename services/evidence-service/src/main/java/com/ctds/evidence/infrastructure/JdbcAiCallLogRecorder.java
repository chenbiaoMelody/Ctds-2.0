package com.ctds.evidence.infrastructure;

import com.ctds.common.guardrail.audit.AiCallLog;
import com.ctds.common.guardrail.audit.AiCallLogRecorder;
import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/**
 * AI 调用审计元数据落库写入器（WBS-3.10.5 / 规格 C-11.5A B2；实现 {@link AiCallLogRecorder}
 * 契约，六项义务条款见契约 Javadoc / DB-137，弱化 = 评审打回项）。
 *
 * <p>审计铁律沿 ADR-005 §3-6：绝不抛错、绝不阻塞——校验拒写与 SQL 失败仅计数 + WARN，
 * 不改变调用结果；超时由既有连接池/驱动配置约束（同步写库，Q5-A，真异步化留真实生产者
 * 出现时再评估）。线程安全：本类无共享可变状态，{@link JdbcTemplate} 与 Micrometer
 * {@link Counter} 均线程安全。
 *
 * <p>六项义务写入侧落点：①按 DDL 列宽校验（拒写 + 丢弃计数，Q1-A 统一拒写不截断）；
 * ②guardrailReason 仅代码形状；③traceId ≤64 平台口径；④参数化 SQL（唯一 INSERT 全占位符）；
 * ⑤written/discarded/failed 三计数暴露（Micrometer，规格 B3）；⑥actor=主体编号（写侧仅保证
 * ≤64 与非空，语义责任在调用方，ADR-005 §3-7 补记：维持 64 不扩列不建映射）。
 */
@Repository
public class JdbcAiCallLogRecorder implements AiCallLogRecorder {

    private static final Logger log = LoggerFactory.getLogger(JdbcAiCallLogRecorder.class);

    private static final String INSERT_SQL =
            "INSERT INTO ai_call_log (trace_id, feature, actor, provider, model, prompt_tokens, "
                    + "completion_tokens, latency_ms, outcome, error_code, guardrail_verdict, "
                    + "guardrail_reason) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";

    /** 义务②代码形状：大写字母/数字/下划线/连字符（含 "-" 缺省与 1008C0015 形态），≤64 由宽度校验覆盖。 */
    private static final Pattern CODE_SHAPE = Pattern.compile("^[A-Z0-9_-]{1,64}$");

    static final String COUNTER_WRITTEN = "ctds.ai.call.log.written";
    static final String COUNTER_DISCARDED = "ctds.ai.call.log.discarded";
    static final String COUNTER_FAILED = "ctds.ai.call.log.failed";

    private final JdbcTemplate jdbcTemplate;
    private final AiCallLogProperties properties;
    private final MeterRegistry meterRegistry;

    public JdbcAiCallLogRecorder(final JdbcTemplate jdbcTemplate, final AiCallLogProperties properties,
            final MeterRegistry meterRegistry) {
        this.jdbcTemplate = jdbcTemplate;
        this.properties = properties;
        this.meterRegistry = meterRegistry;
    }

    @Override
    public void record(final AiCallLog entry) {
        if (!properties.isEnabled()) {
            return;
        }
        final String violation = firstViolation(entry);
        if (violation != null) {
            counter(COUNTER_DISCARDED).increment();
            log.warn("ai_call_log record discarded: {}", violation);
            return;
        }
        try {
            jdbcTemplate.update(INSERT_SQL, entry.traceId(), entry.feature(), entry.actor(),
                    entry.provider(), entry.model(), entry.promptTokens(), entry.completionTokens(),
                    entry.latencyMs(), entry.outcome().name(), entry.errorCode(),
                    entry.guardrailVerdict() == null ? null : entry.guardrailVerdict().name(),
                    entry.guardrailReason());
            counter(COUNTER_WRITTEN).increment();
        } catch (final RuntimeException e) {
            counter(COUNTER_FAILED).increment();
            log.warn("ai_call_log write failed, counted: {} traceId={}",
                    e.getClass().getSimpleName(), entry.traceId());
        }
    }

    /** 返回首个违规描述（不含字段值，防 PII 进日志）；合规返回 null。包内可见便于行为直测。 */
    static String firstViolation(final AiCallLog entry) {
        if (entry == null) {
            return "null record";
        }
        if (overlong(entry.traceId(), 64)) {
            return "trace_id over 64";
        }
        if (overlong(entry.feature(), 64)) {
            return "feature over 64";
        }
        if (overlong(entry.actor(), 64)) {
            return "actor over 64";
        }
        if (overlong(entry.provider(), 64)) {
            return "provider over 64";
        }
        if (overlong(entry.model(), 128)) {
            return "model over 128";
        }
        if (entry.errorCode() != null && entry.errorCode().length() > 16) {
            return "error_code over 16";
        }
        if (!CODE_SHAPE.matcher(entry.guardrailReason()).matches()) {
            return "guardrail_reason not code shape";
        }
        return null;
    }

    private static boolean overlong(final String value, final int limit) {
        return value.length() > limit;
    }

    private Counter counter(final String name) {
        return meterRegistry.counter(name);
    }
}
