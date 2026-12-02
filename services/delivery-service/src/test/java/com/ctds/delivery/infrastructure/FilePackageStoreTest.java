package com.ctds.delivery.infrastructure;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.ctds.delivery.config.DeliveryProperties;
import com.ctds.delivery.domain.DeliveryBizException;
import java.nio.file.Files;
import java.nio.file.Path;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/** 加密包存储安全单测（hifi §5.2）：原子落盘、包标识唯一、缺失 fail-closed。 */
class FilePackageStoreTest {

    @TempDir
    Path temp;

    @Test
    void storeAndRequirePackage() throws Exception {
        final FilePackageStore store = store();
        store.store("DL000001.sm4", new byte[] {1, 2, 3});
        assertThat(store.requirePath("DL000001.sm4")).exists();
        assertThat(Files.readAllBytes(store.requirePath("DL000001.sm4")))
                .containsExactly(1, 2, 3);
    }

    @Test
    void duplicatePackageIdIsRejectedWithoutOverwrite() throws Exception {
        final FilePackageStore store = store();
        store.store("DL000001.sm4", new byte[] {1, 2, 3});
        assertThatThrownBy(() -> store.store("DL000001.sm4", new byte[] {9, 9, 9}))
                .isInstanceOfSatisfying(DeliveryBizException.class,
                        ex -> assertThat(ex.getErrorCode().value()).isEqualTo("1009S0003"));
        assertThat(Files.readAllBytes(store.requirePath("DL000001.sm4")))
                .containsExactly(1, 2, 3);
    }

    @Test
    void missingPackageFailsClosed() {
        final FilePackageStore store = store();
        assertThatThrownBy(() -> store.requirePath("DL000002.sm4"))
                .isInstanceOfSatisfying(DeliveryBizException.class,
                        ex -> assertThat(ex.getErrorCode().value()).isEqualTo("1009S0003"));
    }

    /** DB-53⑥（包存储根 realpath/归一化防线）：包标识归一化后越出或等于存储根 → 1009S0003，
     * 且根外零落盘（路径只由存储根解析，不接受用户路径）。 */
    @Test
    void traversalPackageIdIsRejectedWithoutEscapingRoot() throws Exception {
        final Path rootParent = temp;
        final FilePackageStore store = store();
        assertThatThrownBy(() -> store.store("..", new byte[] {1}))
                .isInstanceOfSatisfying(DeliveryBizException.class,
                        ex -> assertThat(ex.getErrorCode().value()).isEqualTo("1009S0003"));
        assertThatThrownBy(() -> store.store(".", new byte[] {1}))
                .isInstanceOfSatisfying(DeliveryBizException.class,
                        ex -> assertThat(ex.getErrorCode().value()).isEqualTo("1009S0003"));
        assertThatThrownBy(() -> store.store("sub/../../evil", new byte[] {1}))
                .isInstanceOfSatisfying(DeliveryBizException.class,
                        ex -> assertThat(ex.getErrorCode().value()).isEqualTo("1009S0003"));
        assertThatThrownBy(() -> store.requirePath(".."))
                .isInstanceOfSatisfying(DeliveryBizException.class,
                        ex -> assertThat(ex.getErrorCode().value()).isEqualTo("1009S0003"));
        try (var files = Files.list(rootParent)) {
            assertThat(files).as("根外零落盘：仅存储根目录本身").hasSize(1);
        }
    }

    /** DB-143：存储根空 → 序号为 0（启动对齐不动作）。 */
    @Test
    void maxPackageSequenceIsZeroOnEmptyRoot() {
        assertThat(store().maxPackageSequence()).isZero();
    }

    /** DB-143：只认 {@code DL%06d.sm4}，取最大值；非法形态与临时文件一律忽略。 */
    @Test
    void maxPackageSequenceReadsLargestPackageName() throws Exception {
        final FilePackageStore store = store();
        store.store("DL000002.sm4", new byte[] {1});
        store.store("DL000007.sm4", new byte[] {1});
        store.store("DL000010.sm4", new byte[] {1});
        final Path root = temp.resolve("store");
        Files.write(root.resolve("DL000099.txt"), new byte[] {1});
        Files.write(root.resolve("DLabc.sm4"), new byte[] {1});
        Files.write(root.resolve("delivery-x.tmp"), new byte[] {1});
        assertThat(store.maxPackageSequence()).isEqualTo(10);
    }

    /** DB-143 评审修复：只认普通文件——同名目录/符号链接不得抬高序号下界。 */
    @Test
    void maxPackageSequenceIgnoresNonRegularEntries() throws Exception {
        final FilePackageStore store = store();
        store.store("DL000002.sm4", new byte[] {1});
        Files.createDirectory(temp.resolve("store").resolve("DL000900.sm4"));
        assertThat(store.maxPackageSequence()).isEqualTo(2);
    }

    /** DB-143 评审修复：序号位数上界 = `delivery_no VARCHAR(16)` 容量（DL + 14 位），超界名忽略。 */
    @Test
    void maxPackageSequenceIgnoresOverlongSequenceNames() throws Exception {
        final FilePackageStore store = store();
        final Path root = temp.resolve("store");
        store.store("DL000002.sm4", new byte[] {1});
        Files.write(root.resolve("DL999999999999999999.sm4"), new byte[] {1});
        Files.write(root.resolve("DL123456789012345.sm4"), new byte[] {1});
        assertThat(store.maxPackageSequence()).as("15 位以上不得参与对齐").isEqualTo(2);
        Files.write(root.resolve("DL12345678901234.sm4"), new byte[] {1});
        assertThat(store.maxPackageSequence()).as("14 位为允许的最大位数").isEqualTo(12345678901234L);
    }

    /** DB-143：存储根未配置（不可用）→ 0，启动对齐跳过，不抛异常。 */
    @Test
    void maxPackageSequenceIsZeroWhenStoreUnavailable() {
        final FilePackageStore store = new FilePackageStore(new DeliveryProperties());
        store.init();
        assertThat(store.available()).isFalse();
        assertThat(store.maxPackageSequence()).isZero();
    }

    private FilePackageStore store() {
        final DeliveryProperties properties = new DeliveryProperties();
        properties.setStorageRoot(temp.resolve("store").toString());
        final FilePackageStore store = new FilePackageStore(properties);
        store.init();
        return store;
    }
}
