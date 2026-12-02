package com.ctds.delivery;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;

import com.ctds.delivery.domain.DeliveryRepository;
import com.ctds.delivery.support.SharedMySqlContainer;
import com.ctds.delivery.support.StubDependencyServer;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Base64;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * DB-143 回归（S2）：**数据库重建后存储根仍持有上一代加密包**时，首次 FILE 交付必须一次成功。
 *
 * <p>缺陷机理：包标识 = 交付编号（`DL%06d`），编号来自数据库内序列表 `delivery_no_seq`；存储根是
 * 持久目录。数据库重建（新环境 / 备份恢复 / E2E 重建库）后序号从 1 重新开始，而上一代的
 * `DL000002.sm4` 等文件仍在，`FilePackageStore.store` 命中「包已存在即拒」分支 → 500 `1009S0003`，
 * 交付记录不落库，残留下的旧包看似「已落盘却无记录」；只有序号越过全部残留编号后才会成功
 * （实测 2026-12-01：DL000002~DL000005 连续四次失败，DL000006 成功）。</p>
 *
 * <p>本用例在 Spring 上下文启动**之前**把残留包写入存储根，因此启动对齐若不生效即失败（红基线）。</p>
 */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.MOCK,
        properties = {
            "ctds.audit.enabled=false",
            "ctds.delivery.file.max-bytes=1024"
        })
@AutoConfigureMockMvc
@ActiveProfiles("mysql")
@Testcontainers(disabledWithoutDocker = true)
class DeliveryStorageRestoreIntegrationTest {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    private static final StubDependencyServer STUB;
    private static final Path SOURCE_ROOT;
    private static final Path STORAGE_ROOT;
    private static final Path KEY_FILE;
    private static final String REQUESTER = "S-restore-req";
    private static final String PROVIDER = "S-restore-prov";
    /** 上一代数据库遗留的包编号（本用例的残留文件）。 */
    private static final String STALE_PACKAGE_ID = "DL000002.sm4";
    private static final byte[] STALE_BYTES =
            "STALE-PACKAGE-FROM-PREVIOUS-DATABASE".getBytes(StandardCharsets.UTF_8);

    static {
        try {
            STUB = new StubDependencyServer();
            SOURCE_ROOT = Files.createTempDirectory("db143-restore-source-");
            STORAGE_ROOT = Files.createTempDirectory("db143-restore-storage-");
            KEY_FILE = Files.createTempFile("db143-restore-", ".keys");
            final String key = Base64.getEncoder()
                    .encodeToString("0123456789abcdef".getBytes(StandardCharsets.UTF_8));
            Files.writeString(KEY_FILE, "delivery-file=" + key + System.lineSeparator(),
                    StandardCharsets.UTF_8);
            Files.writeString(SOURCE_ROOT.resolve("sample.csv"),
                    "id,name" + System.lineSeparator() + "1,alpha" + System.lineSeparator(),
                    StandardCharsets.UTF_8);
            // 关键前置：数据库尚未创建，存储根已持有上一代包
            Files.write(STORAGE_ROOT.resolve(STALE_PACKAGE_ID), STALE_BYTES);
        } catch (final Exception e) {
            throw new IllegalStateException("测试支撑初始化失败", e);
        }
    }

    @DynamicPropertySource
    static void properties(final DynamicPropertyRegistry registry) {
        SharedMySqlContainer.register(registry, "ctds_delivery_restore_it");
        registry.add("ctds.delivery.contract.base-url", STUB::baseUrl);
        registry.add("ctds.delivery.catalog.base-url", STUB::baseUrl);
        registry.add("ctds.delivery.source-root", SOURCE_ROOT::toString);
        registry.add("ctds.delivery.storage-root", STORAGE_ROOT::toString);
        registry.add("ctds.crypto.local.key-file", KEY_FILE::toString);
        registry.add("ctds.delivery.files[0].file-id", () -> "sample-dataset");
        registry.add("ctds.delivery.files[0].product-id", () -> 13L);
        registry.add("ctds.delivery.files[0].path", () -> "sample.csv");
        registry.add("ctds.delivery.files[0].display-name", () -> "演示数据集.csv");
    }

    @AfterAll
    static void stop() {
        STUB.stop();
    }

    @Autowired
    private MockMvc mockMvc;
    @Autowired
    private JdbcTemplate jdbc;
    @Autowired
    private DeliveryRepository deliveryRepository;

    @Test
    void firstFileDeliverySucceedsAfterDatabaseRebuild() throws Exception {
        STUB.respondSummary("CO000001", 13, "演示数据集", REQUESTER, PROVIDER, "EFFECTIVE");
        STUB.respondProduct(13, "DATASET");
        STUB.respondCheckAllowed();

        final MvcResult first = mockMvc.perform(post("/api/v1/deliveries")
                .header("X-Ctds-Subject", REQUESTER).header("X-Ctds-Roles", "requester")
                .header("X-Idempotency-Key", "idem-restore-first")
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"contractNo\":\"CO000001\",\"deliveryType\":\"FILE\","
                        + "\"fileId\":\"sample-dataset\",\"purpose\":\"风控建模\","
                        + "\"territory\":\"本市域\"}")).andReturn();

        assertThat(first.getResponse().getStatus())
                .as("数据库重建后首次交付不得命中残留包（1009S0003）")
                .isEqualTo(200);
        final JsonNode data = MAPPER.readTree(
                first.getResponse().getContentAsString(StandardCharsets.UTF_8)).path("data");
        assertThat(data.path("result").asText()).isEqualTo("SUCCESS");
        final String deliveryNo = data.path("deliveryNo").asText();
        assertThat(deliveryNo)
                .as("编号须越过上一代残留包编号 DL000002")
                .isEqualTo("DL000003");
        assertThat(data.path("packageId").asText()).isEqualTo(deliveryNo + ".sm4");

        assertThat(jdbc.queryForObject("SELECT COUNT(*) FROM delivery", Integer.class)).isEqualTo(1);
        assertThat(jdbc.queryForObject("SELECT package_id FROM delivery WHERE delivery_no = ?",
                String.class, deliveryNo)).isEqualTo(deliveryNo + ".sm4");
        assertThat(jdbc.queryForObject("SELECT next_no FROM delivery_no_seq WHERE id = 1",
                Long.class)).isEqualTo(3L);
        assertThat(jdbc.queryForObject("SELECT COUNT(*) FROM delivery_action_log WHERE result = "
                + "'FAILURE'", Integer.class)).as("修复后首次交付不得留下失败留痕").isZero();

        // 评审修复④：下界对齐「只增不减 + 幂等」需真实库断言（改回 next_no = :sequence 会在此失败）
        deliveryRepository.ensureDeliveryNoAtLeast(1L);
        assertThat(jdbc.queryForObject("SELECT next_no FROM delivery_no_seq WHERE id = 1",
                Long.class)).as("对齐不得回退序号").isEqualTo(3L);
        deliveryRepository.ensureDeliveryNoAtLeast(3L);
        assertThat(jdbc.queryForObject("SELECT next_no FROM delivery_no_seq WHERE id = 1",
                Long.class)).as("同值对齐幂等").isEqualTo(3L);

        assertThat(Files.readAllBytes(STORAGE_ROOT.resolve(deliveryNo + ".sm4"))).isNotEmpty();
        assertThat(Files.readAllBytes(STORAGE_ROOT.resolve(STALE_PACKAGE_ID)))
                .as("残留包不得被覆盖或删除")
                .containsExactly(STALE_BYTES);
        assertThat(storageFileCount()).as("仅残留包 + 本次新包").isEqualTo(2);

        final MvcResult replay = mockMvc.perform(post("/api/v1/deliveries")
                .header("X-Ctds-Subject", REQUESTER).header("X-Ctds-Roles", "requester")
                .header("X-Idempotency-Key", "idem-restore-first")
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"contractNo\":\"CO000001\",\"deliveryType\":\"FILE\","
                        + "\"fileId\":\"sample-dataset\",\"purpose\":\"风控建模\","
                        + "\"territory\":\"本市域\"}")).andReturn();
        assertThat(replay.getResponse().getStatus()).isEqualTo(200);
        assertThat(MAPPER.readTree(replay.getResponse().getContentAsString(StandardCharsets.UTF_8))
                .path("data").path("deliveryNo").asText()).isEqualTo(deliveryNo);
        assertThat(jdbc.queryForObject("SELECT COUNT(*) FROM delivery", Integer.class))
                .as("幂等重放不得产生第二条交付")
                .isEqualTo(1);
        assertThat(storageFileCount()).isEqualTo(2);

        final MvcResult download = mockMvc.perform(get("/api/v1/deliveries/" + deliveryNo + "/package")
                .header("X-Ctds-Subject", REQUESTER).header("X-Ctds-Roles", "requester")).andReturn();
        assertThat(download.getResponse().getStatus()).isEqualTo(200);
        assertThat(download.getResponse().getContentAsByteArray()).isNotEmpty();
        final String checksum = jdbc.queryForObject(
                "SELECT checksum FROM delivery WHERE delivery_no = ?", String.class, deliveryNo);
        assertThat(download.getResponse().getHeader("X-Ctds-Sm3"))
                .as("下载响应校验值须与交付记录一致").isEqualTo(checksum);
    }

    private long storageFileCount() throws Exception {
        try (var files = Files.list(STORAGE_ROOT)) {
            return files.count();
        }
    }
}
