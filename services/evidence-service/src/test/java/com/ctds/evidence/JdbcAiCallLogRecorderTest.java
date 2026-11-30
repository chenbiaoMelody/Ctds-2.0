package com.ctds.evidence;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.ctds.common.guardrail.audit.AiCallLog;
import com.ctds.common.guardrail.audit.AiCallOutcome;
import com.ctds.common.guardrail.api.GuardrailVerdict;
import com.ctds.evidence.infrastructure.AiCallLogProperties;
import com.ctds.evidence.infrastructure.JdbcAiCallLogRecorder;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * WBS-3.10.5（hifi §6.3 / 规格 C-11.5A B2/B3）：落库写入器离线单测——六项义务写入侧逐条
 * 双向（超限/形状拒写 + 丢弃计数、恰宽边界放行、参数化 SQL 形状锁定、SQL 失败计数不抛出）、
 * 开关三态、计数器名锁定（义务⑤）。JdbcTemplate 用 Mockito 模拟（零 DB、断网可跑）；
 * 计数用 SimpleMeterRegistry 实例。
 */
class JdbcAiCallLogRecorderTest {

    private static final String WRITTEN = "ctds.ai.call.log.written";
    private static final String DISCARDED = "ctds.ai.call.log.discarded";
    private static final String FAILED = "ctds.ai.call.log.failed";

    private JdbcTemplate jdbc;
    private SimpleMeterRegistry registry;
    private AiCallLogProperties properties;
    private JdbcAiCallLogRecorder recorder;

    @BeforeEach
    void setUp() {
        jdbc = mock(JdbcTemplate.class);
        registry = new SimpleMeterRegistry();
        properties = new AiCallLogProperties();
        properties.setEnabled(true);
        recorder = new JdbcAiCallLogRecorder(jdbc, properties, registry);
    }

    @Test
    @DisplayName("默认关闭态：零 SQL、零计数（安全默认 = 等效 NOOP，规格 B3）")
    void disabledRecorderMustNotTouchSqlOrCounters() {
        properties.setEnabled(false);
        recorder.record(validLog());

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertNull(registry.find(WRITTEN).counter());
        assertNull(registry.find(DISCARDED).counter());
        assertNull(registry.find(FAILED).counter());
    }

    @Test
    @DisplayName("开启态合法记录：12 参数逐项断言（枚举名/可空 errorCode/归一 reason）+ written=1")
    void enabledRecorderWritesTwelveParameterizedArguments() {
        recorder.record(validLog());

        final ArgumentCaptor<String> sql = ArgumentCaptor.forClass(String.class);
        verify(jdbc).update(sql.capture(), eq("trace-1"), eq("corpus_summary"), eq("S1"), eq("glm"),
                eq("glm-4"), eq(10), eq(20), eq(30), eq("SUCCESS"), isNull(), eq("ALLOW"), eq("-"));
        // 义务④参数化锁定：INSERT 语句恰 12 个占位符、零字符串拼接引号
        assertEquals(12, sql.getValue().chars().filter(ch -> ch == '?').count(),
                "参数化 SQL 必须恰 12 个占位符（义务④）");
        assertEquals(-1L, (long) sql.getValue().indexOf('\''),
                "写入 SQL 禁止字符串拼接（义务④）");
        assertEquals(1.0d, registry.get(WRITTEN).counter().count());
    }

    @Test
    @DisplayName("逐列超限拒写（义务①）：trace_id 65 字符 → 零 SQL + discarded=1")
    void overlongTraceIdMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("t".repeat(65), "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
        assertNull(registry.find(WRITTEN).counter());
    }

    @Test
    @DisplayName("逐列超限拒写（义务①）：feature 65 字符 → 零 SQL + discarded=1")
    void overlongFeatureMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "f".repeat(65), "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
        assertNull(registry.find(WRITTEN).counter());
    }

    @Test
    @DisplayName("逐列超限拒写（义务①）：actor 65 字符 → 零 SQL + discarded=1")
    void overlongActorMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "a".repeat(65), "glm", "glm-4",
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
        assertNull(registry.find(WRITTEN).counter());
    }

    @Test
    @DisplayName("逐列超限拒写（义务①）：provider 65 字符 → 零 SQL + discarded=1")
    void overlongProviderMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "S1", "p".repeat(65), "glm-4",
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
        assertNull(registry.find(WRITTEN).counter());
    }

    @Test
    @DisplayName("逐列超限拒写（义务①）：model 129 字符 → 拒写")
    void overlongModelMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "S1", "glm", "m".repeat(129),
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
    }

    @Test
    @DisplayName("逐列超限拒写（义务①）：error_code 17 字符 → 拒写")
    void overlongErrorCodeMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.FAILURE, "c".repeat(17), null, null));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
    }

    @Test
    @DisplayName("guardrailReason 仅代码形状（义务②）：自由文本/中文 → 拒写")
    void freeTextGuardrailReasonMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.DENIED, null, GuardrailVerdict.DENY, "拒绝：内容不合规"));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
    }

    @Test
    @DisplayName("guardrailReason 仅代码形状（义务②）：小写自由文本 → 拒写")
    void lowercaseGuardrailReasonMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.DENIED, null, GuardrailVerdict.DENY, "guardrail_denied"));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
    }

    @Test
    @DisplayName("guardrailReason 仅代码形状（义务②）：含空格 → 拒写")
    void spacedGuardrailReasonMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.DENIED, null, GuardrailVerdict.DENY, "GUARDRAIL DENIED"));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
    }

    @Test
    @DisplayName("guardrailReason 超 64 字符（义务②）：65 个合法字符 → 拒写")
    void overlongGuardrailReasonMustDiscardWithoutSql() {
        recorder.record(new AiCallLog("trace-1", "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.DENIED, null, GuardrailVerdict.DENY, "G".repeat(65)));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
    }

    @Test
    @DisplayName("恰宽边界放行（义务①/②双向）：64/64/64/64/128/16/64 全部恰等 → written=1")
    void exactWidthValuesMustBeAccepted() {
        recorder.record(new AiCallLog("t".repeat(64), "f".repeat(64), "a".repeat(64), "p".repeat(64),
                "m".repeat(128), 10, 20, 30, AiCallOutcome.DENIED, "c".repeat(16),
                GuardrailVerdict.DENY, "GUARDRAIL_DENIED"));

        verify(jdbc).update(anyString(), eq("t".repeat(64)), eq("f".repeat(64)), eq("a".repeat(64)),
                eq("p".repeat(64)), eq("m".repeat(128)), eq(10), eq(20), eq(30), eq("DENIED"),
                eq("c".repeat(16)), eq("DENY"), eq("GUARDRAIL_DENIED"));
        assertEquals(1.0d, registry.get(WRITTEN).counter().count());
        assertNull(registry.find(DISCARDED).counter(), "恰宽边界放行不得产生丢弃计数");
    }

    @Test
    @DisplayName("SQL 失败（义务⑤+铁律）：不抛出、failed=1、written 不动")
    void sqlFailureMustCountAndNeverThrow() {
        when(jdbc.update(anyString(), any(Object[].class))).thenThrow(new RuntimeException("db down"));

        assertDoesNotThrow(() -> recorder.record(validLog()));
        assertEquals(1.0d, registry.get(FAILED).counter().count());
        assertNull(registry.find(WRITTEN).counter());
    }

    @Test
    @DisplayName("null 记录防御（铁律绝不抛错）：拒写计数、不抛出")
    void nullRecordMustDiscardWithoutThrowing() {
        assertDoesNotThrow(() -> recorder.record(null));

        verify(jdbc, never()).update(anyString(), any(Object[].class));
        assertEquals(1.0d, registry.get(DISCARDED).counter().count());
    }

    @Test
    @DisplayName("计数随事件递增（义务⑤）：连续两条 → written/discarded/failed 各 2.0")
    void countersAccumulateAcrossEvents() {
        recorder.record(validLog());
        recorder.record(validLog());
        assertEquals(2.0d, registry.get(WRITTEN).counter().count());

        recorder.record(new AiCallLog("t".repeat(65), "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null));
        recorder.record(new AiCallLog("t".repeat(65), "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null));
        assertEquals(2.0d, registry.get(DISCARDED).counter().count());

        when(jdbc.update(anyString(), any(Object[].class))).thenThrow(new RuntimeException("db down"));
        recorder.record(validLog());
        recorder.record(validLog());
        assertEquals(2.0d, registry.get(FAILED).counter().count());
    }

    @Test
    @DisplayName("默认配置关闭（安全默认，规格 B3）：未显式配置时 enabled=false")
    void propertiesDefaultToDisabled() {
        assertFalse(new AiCallLogProperties().isEnabled());
    }

    private AiCallLog validLog() {
        return new AiCallLog("trace-1", "corpus_summary", "S1", "glm", "glm-4",
                10, 20, 30, AiCallOutcome.SUCCESS, null, GuardrailVerdict.ALLOW, null);
    }
}
