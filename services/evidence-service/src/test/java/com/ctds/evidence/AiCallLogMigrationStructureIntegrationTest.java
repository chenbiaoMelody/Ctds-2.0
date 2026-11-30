package com.ctds.evidence;

import static org.assertj.core.api.Assertions.assertThat;

import com.ctds.common.guardrail.audit.AiCallLog;
import com.ctds.common.guardrail.audit.AiCallOutcome;
import com.ctds.common.guardrail.api.GuardrailVerdict;
import com.ctds.evidence.infrastructure.JdbcAiCallLogRecorder;
import com.ctds.evidence.support.SharedMySqlContainer;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * WBS-3.10.5（hifi §6.4 / 规格 C-11.5A B1/B2）：V7 迁移结构锚——真实 MySQL 8 容器实跑
 * Flyway V1~V7，断言 {@code ai_call_log} 落库、14 列名序逐字对齐定稿清单（零内容列）、
 * 两索引齐备，以及开启态写入冒烟（Bean 实插恰 1 行、字段回读一致）。
 * 本机 Docker 未运行时整类跳过（门禁不红）。逐类建库名防 flyway_schema_history 冲突
 * （沿 {@link AiConfigMigrationStructureIntegrationTest} 先例）。
 */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.MOCK,
        properties = {"ctds.ai.call.log.enabled=true"})
@ActiveProfiles("mysql")
@Testcontainers(disabledWithoutDocker = true)
class AiCallLogMigrationStructureIntegrationTest {

    @DynamicPropertySource
    static void datasource(final DynamicPropertyRegistry registry) {
        SharedMySqlContainer.register(registry, "ctds_evidence_aicalllog_it");
    }

    @Autowired
    private JdbcTemplate jdbc;

    @Autowired
    private JdbcAiCallLogRecorder recorder;

    @Test
    void aiCallLogTableExistsAfterFlyway() {
        final Integer tables = jdbc.queryForObject(
                "SELECT COUNT(*) FROM information_schema.tables "
                        + "WHERE table_schema = DATABASE() AND table_name = 'ai_call_log'",
                Integer.class);
        assertThat(tables).as("V7 全仓唯一建表入口（规格 C-11.5A B1）").isEqualTo(1);
    }

    @Test
    void columnsMatchReservedDdlExactly() {
        final List<Map<String, Object>> columns = jdbc.queryForList(
                "SELECT column_name AS name, column_type AS type, is_nullable AS nullable, "
                        + "column_default AS default_value, extra AS extra, column_comment AS comment "
                        + "FROM information_schema.columns "
                        + "WHERE table_schema = DATABASE() AND table_name = 'ai_call_log' "
                        + "ORDER BY ordinal_position");
        assertThat(columns).extracting(column -> column.get("name")).containsExactly(
                "id", "trace_id", "feature", "actor", "provider", "model",
                "prompt_tokens", "completion_tokens", "latency_ms", "outcome", "error_code",
                "guardrail_verdict", "guardrail_reason", "created_at");
        assertThat(columns).extracting(column -> column.get("name"))
                .as("零 prompt/响应原文列（隐私红线，规格 B4）")
                .doesNotContain("prompt", "response", "content", "messages", "secret");
        assertColumn(columns.get(0), "id", "bigint", "NO", null, "auto_increment", "主键");
        assertColumn(columns.get(1), "trace_id", "varchar(64)", "NO", "-", "",
                "链路追踪 ID（与平台 traceId 同源）");
        assertColumn(columns.get(2), "feature", "varchar(64)", "NO", "-", "",
                "业务用途（如 corpus_summary）");
        assertColumn(columns.get(3), "actor", "varchar(64)", "NO", "-", "", "调用主体");
        assertColumn(columns.get(4), "provider", "varchar(64)", "NO", "-", "", "模型服务商");
        assertColumn(columns.get(5), "model", "varchar(128)", "NO", "-", "", "模型标识");
        assertColumn(columns.get(6), "prompt_tokens", "int", "NO", "0", "", "输入 token 数");
        assertColumn(columns.get(7), "completion_tokens", "int", "NO", "0", "", "输出 token 数");
        assertColumn(columns.get(8), "latency_ms", "int", "YES", null, "", "耗时毫秒");
        assertColumn(columns.get(9), "outcome", "varchar(16)", "NO", null, "",
                "结果：SUCCESS / DENIED / FAILURE");
        assertColumn(columns.get(10), "error_code", "varchar(16)", "YES", null, "",
                "失败时的平台错误码（V1.5 映射）");
        assertColumn(columns.get(11), "guardrail_verdict", "varchar(16)", "YES", null, "",
                "护栏判定：ALLOW / DENY");
        assertColumn(columns.get(12), "guardrail_reason", "varchar(64)", "YES", null, "",
                "护栏可读原因码");
        assertColumn(columns.get(13), "created_at", "datetime(3)", "NO", "CURRENT_TIMESTAMP(3)",
                "DEFAULT_GENERATED", "创建时间（V1.5 建表/连接须统一 UTC 会话时区）");
    }

    @Test
    void tableOptionsMatchReservedDdl() {
        final Map<String, Object> table = jdbc.queryForMap(
                "SELECT engine AS engine, table_collation AS collation, table_comment AS comment "
                        + "FROM information_schema.tables "
                        + "WHERE table_schema = DATABASE() AND table_name = 'ai_call_log'");
        assertThat(table.get("engine")).isEqualTo("InnoDB");
        assertThat((String) table.get("collation")).startsWith("utf8mb4");
        assertThat(table.get("comment")).isEqualTo("AI 调用审计日志（V1.5 启用）");
    }

    @Test
    void twoBusinessIndexesExist() {
        final List<Map<String, Object>> indexes = jdbc.queryForList(
                "SELECT index_name AS name, column_name AS column_name, non_unique AS non_unique "
                        + "FROM information_schema.statistics "
                        + "WHERE table_schema = DATABASE() AND table_name = 'ai_call_log'");
        assertThat(indexes).hasSize(3);
        assertIndex(indexes, "PRIMARY", "id", 0);
        assertIndex(indexes, "idx_ai_call_log_trace", "trace_id", 1);
        assertIndex(indexes, "idx_ai_call_log_created", "created_at", 1);
    }

    private static void assertColumn(final Map<String, Object> column, final String name,
            final String type, final String nullable, final String defaultValue,
            final String extra, final String comment) {
        assertThat(column.get("name")).as(name + ".name").isEqualTo(name);
        assertThat(column.get("type")).as(name + ".type").isEqualTo(type);
        assertThat(column.get("nullable")).as(name + ".nullable").isEqualTo(nullable);
        assertThat(column.get("default_value")).as(name + ".default").isEqualTo(defaultValue);
        assertThat(column.get("extra")).as(name + ".extra").isEqualTo(extra);
        assertThat(column.get("comment")).as(name + ".comment").isEqualTo(comment);
    }

    private static void assertIndex(final List<Map<String, Object>> indexes, final String name,
            final String column, final int nonUnique) {
        assertThat(indexes).anySatisfy(index -> {
            assertThat(index.get("name")).isEqualTo(name);
            assertThat(index.get("column_name")).isEqualTo(column);
            assertThat(((Number) index.get("non_unique")).intValue()).isEqualTo(nonUnique);
        });
    }

    @Test
    void enabledRecorderInsertsSingleReadableRow() {
        recorder.record(new AiCallLog("trace-it-1", "corpus_summary", "S-IT", "glm", "glm-4.6",
                7, 3, 42, AiCallOutcome.DENIED, "1000C0001", GuardrailVerdict.DENY, "GUARDRAIL_DENIED"));

        final Integer count = jdbc.queryForObject(
                "SELECT COUNT(*) FROM ai_call_log", Integer.class);
        assertThat(count).as("开启态实插恰 1 行").isEqualTo(1);

        final Map<String, Object> row = jdbc.queryForMap(
                "SELECT trace_id, feature, actor, provider, model, prompt_tokens, completion_tokens, "
                        + "latency_ms, outcome, error_code, guardrail_verdict, guardrail_reason "
                        + "FROM ai_call_log WHERE trace_id = ?", "trace-it-1");
        assertThat(row.get("feature")).isEqualTo("corpus_summary");
        assertThat(row.get("actor")).isEqualTo("S-IT");
        assertThat(row.get("provider")).isEqualTo("glm");
        assertThat(row.get("model")).isEqualTo("glm-4.6");
        assertThat(row.get("prompt_tokens")).isEqualTo(7);
        assertThat(row.get("completion_tokens")).isEqualTo(3);
        assertThat(row.get("latency_ms")).isEqualTo(42);
        assertThat(row.get("outcome")).isEqualTo("DENIED");
        assertThat(row.get("error_code")).isEqualTo("1000C0001");
        assertThat(row.get("guardrail_verdict")).isEqualTo("DENY");
        assertThat(row.get("guardrail_reason")).isEqualTo("GUARDRAIL_DENIED");
    }
}
