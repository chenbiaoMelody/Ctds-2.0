package com.ctds.common.guardrail;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

class AiCallLogDdlReserveTest {

    private static final List<String> EXPECTED_COLUMNS = List.of(
            "id", "trace_id", "feature", "actor", "provider", "model",
            "prompt_tokens", "completion_tokens", "latency_ms", "outcome", "error_code",
            "guardrail_verdict", "guardrail_reason", "created_at");

    private static final List<String> FORBIDDEN_COLUMNS = List.of(
            "prompt", "prompt_text", "messages", "message", "response", "content",
            "request", "payload", "secret", "password", "key");

    private static final Set<String> SKIPPED_DIRS = Set.of(
            ".git", "target", "node_modules", "build-output", "dist");

    /** E-03 六项义务条款的稳定标记（与 AiCallLogRecorder 契约条款逐字对应，DB-137）。 */
    private static final List<String> E03_OBLIGATION_MARKERS = List.of(
            "按 DDL 列宽校验/截断",
            "trace_id / feature / actor / provider ≤64",
            "model ≤128",
            "error_code ≤16",
            "guardrail_reason ≤64",
            "仅代码形状",
            "traceId 复用平台 ≤64 口径",
            "参数化 SQL",
            "丢弃/失败计数",
            "主体编号");

    @Test
    @DisplayName("T10 DDL 启用边界：14 列、两索引、零内容列、V7 启用声明（V1.0 预留口径翻转留痕，规格 C-11.5A）")
    void reservedDdlShouldMatchContract() throws IOException {
        final Path ddl = repoRoot().resolve(Path.of("deploy", "sql", "ai-call-log.sql"));
        assertTrue(Files.isRegularFile(ddl), "reserved DDL must exist: " + ddl);
        final String sql = Files.readString(ddl, StandardCharsets.UTF_8);

        final List<String> columns = parseColumns(sql);
        assertEquals(EXPECTED_COLUMNS, columns);
        for (final String column : columns) {
            assertFalse(FORBIDDEN_COLUMNS.contains(column), "content column must not exist: " + column);
        }

        assertTrue(sql.contains("CREATE TABLE IF NOT EXISTS ai_call_log"));
        assertTrue(sql.contains("KEY idx_ai_call_log_trace (trace_id)"));
        assertTrue(sql.contains("KEY idx_ai_call_log_created (created_at)"));
        assertTrue(sql.contains("SUCCESS / DENIED / FAILURE"));
        assertTrue(sql.contains("ALLOW / DENY"));
        // 翻转留痕（2026-11-29，规格 C-11.5A B1-3/B1-4）：V1.0 预留口径翻转为"已启用（V7 承载）"；
        // 历史口径短语逐字保留于 DDL 头注释，存在性断言保持。
        assertTrue(sql.contains("已启用——由 evidence-service V7 迁移承载"));
        assertTrue(sql.contains("唯一建表入口"));
        assertTrue(sql.contains("仅表结构预留"));
        assertTrue(sql.contains("禁止在 V1.0 建表或写入"));
        assertTrue(sql.contains("V1.5 由 C-8.4 / C-11.5 填充归属服务与 Flyway 实施"));
        assertFalse(sql.toUpperCase(Locale.ROOT).contains("INSERT INTO"));
    }

    /**
     * 翻转留痕（2026-11-29，规格 C-11.5A B1-3）：历史口径 = "V1.0 零迁移"（全仓无脚本，
     * 原 {@code repositoryShouldHaveNoAiCallLogMigration}）；随 V1.5 落库卡（WBS-3.10.5）
     * 翻转为"V7 唯一迁移入口"——翻转属规格明示的变更结果，非测试弱化。
     * 两面锁定：全仓恰一处且路径锁定 evidence-service V7；V7 结构与定稿 DDL 逐字相等。
     */
    @Test
    @DisplayName("T10 V7 唯一迁移入口：全仓恰一处 ai_call_log 迁移且结构与定稿 DDL 逐字相等")
    void repositoryShouldHaveSingleAiCallLogMigration() throws IOException {
        final List<String> hits = new ArrayList<>();
        try (Stream<Path> walk = Files.walk(repoRoot())) {
            walk.filter(Files::isRegularFile)
                    .filter(path -> !isSkipped(path))
                    .filter(path -> path.toAbsolutePath().toString()
                            .replace('\\', '/').contains("/src/main/resources/db/migration/"))
                    .filter(path -> path.getFileName().toString().toLowerCase(Locale.ROOT)
                            .replace("-", "_").contains("ai_call_log"))
                    .forEach(path -> hits.add(repoRoot().relativize(path).toString()));
        }
        assertEquals(1, hits.size(), "ai_call_log migration must exist exactly once: " + hits);
        assertEquals("services/evidence-service/src/main/resources/db/migration/V7__enable_ai_call_log.sql",
                hits.get(0).replace('\\', '/'), "migration path must be evidence-service V7");

        final String v7Sql = Files.readString(repoRoot().resolve(hits.get(0)), StandardCharsets.UTF_8);
        final Path ddl = repoRoot().resolve(Path.of("deploy", "sql", "ai-call-log.sql"));
        final String ddlSql = Files.readString(ddl, StandardCharsets.UTF_8);
        assertEquals(parseColumns(ddlSql), parseColumns(v7Sql), "column list must match reserved DDL");
        assertEquals(parseVarcharWidths(ddlSql), parseVarcharWidths(v7Sql),
                "varchar widths must match reserved DDL");
        assertTrue(v7Sql.contains("CREATE TABLE IF NOT EXISTS ai_call_log"));
        assertTrue(v7Sql.contains("KEY idx_ai_call_log_trace (trace_id)"));
        assertTrue(v7Sql.contains("KEY idx_ai_call_log_created (created_at)"));
        assertTrue(v7Sql.contains("SUCCESS / DENIED / FAILURE"));
        assertTrue(v7Sql.contains("ALLOW / DENY"));
    }

    @Test
    @DisplayName("T10 列宽↔契约上限逐列锁定：全表 9 个 VARCHAR 列宽度映射（hifi E-03 / DB-137）")
    void ddlVarcharWidthsShouldMatchContractLimits() throws IOException {
        final Path ddl = repoRoot().resolve(Path.of("deploy", "sql", "ai-call-log.sql"));
        assertTrue(Files.isRegularFile(ddl), "reserved DDL must exist: " + ddl);
        final String sql = Files.readString(ddl, StandardCharsets.UTF_8);
        assertEquals(expectedVarcharWidths(), parseVarcharWidths(sql));
    }

    @Test
    @DisplayName("T10 E-03 六项义务条款锁定：Recorder 契约条款删改即转红（DB-137）")
    void recorderJavadocShouldCarryE03ObligationClauses() throws IOException {
        final Path source = repoRoot().resolve(Path.of("common", "guardrail", "src", "main", "java",
                "com", "ctds", "common", "guardrail", "audit", "AiCallLogRecorder.java"));
        assertTrue(Files.isRegularFile(source), "recorder contract source must exist: " + source);
        final String text = Files.readString(source, StandardCharsets.UTF_8);
        for (final String marker : E03_OBLIGATION_MARKERS) {
            assertTrue(text.contains(marker), "E-03 obligation clause missing: " + marker);
        }
    }

    private static Map<String, Integer> expectedVarcharWidths() {
        final Map<String, Integer> widths = new LinkedHashMap<>();
        widths.put("trace_id", 64);
        widths.put("feature", 64);
        widths.put("actor", 64);
        widths.put("provider", 64);
        widths.put("model", 128);
        widths.put("outcome", 16);
        widths.put("error_code", 16);
        widths.put("guardrail_verdict", 16);
        widths.put("guardrail_reason", 64);
        return widths;
    }

    private static Map<String, Integer> parseVarcharWidths(final String sql) {
        final Map<String, Integer> widths = new LinkedHashMap<>();
        final Pattern varchar = Pattern.compile("^([a-z_]+)\\s+VARCHAR\\s*\\(\\s*(\\d+)\\s*\\)",
                Pattern.CASE_INSENSITIVE);
        for (final String rawLine : sql.split("\\R")) {
            String line = rawLine.trim();
            if (line.startsWith("--") || line.isEmpty()) {
                continue;
            }
            if (line.startsWith(",")) {
                line = line.substring(1).trim();
            }
            final Matcher matcher = varchar.matcher(line);
            if (matcher.find()) {
                widths.put(matcher.group(1).toLowerCase(Locale.ROOT), Integer.valueOf(matcher.group(2)));
            }
        }
        return widths;
    }

    private static List<String> parseColumns(final String sql) {
        final List<String> columns = new ArrayList<>();
        for (final String rawLine : sql.split("\\R")) {
            String line = rawLine.trim();
            if (line.startsWith(",")) {
                line = line.substring(1).trim();
            }
            if (line.isEmpty() || line.startsWith("--") || line.startsWith("CREATE TABLE")
                    || line.startsWith("PRIMARY KEY") || line.startsWith("KEY ")
                    || line.startsWith("CONSTRAINT") || line.startsWith(")")) {
                continue;
            }
            columns.add(line.split("\\s+")[0]);
        }
        return columns;
    }

    private static boolean isSkipped(final Path path) {
        for (final Path part : repoRoot().relativize(path.toAbsolutePath())) {
            if (SKIPPED_DIRS.contains(part.toString())) {
                return true;
            }
        }
        return false;
    }

    private static Path repoRoot() {
        return Path.of("..", "..").normalize().toAbsolutePath();
    }
}