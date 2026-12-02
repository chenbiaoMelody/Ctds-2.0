package com.ctds.delivery.infrastructure;

import com.ctds.delivery.config.DeliveryProperties;
import com.ctds.delivery.domain.DeliveryBizException;
import com.ctds.delivery.domain.DeliveryErrorCodes;
import jakarta.annotation.PostConstruct;
import java.io.IOException;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

/**
 * 加密交付包存储（hifi §5.2）：包只写加密信封；明文不落盘。包标识由服务生成，
 * 路径由存储根 + 标识解析（不接受用户路径）；原子落盘，失败不留半写包。
 */
@Component
public class FilePackageStore {

    private static final Logger log = LoggerFactory.getLogger(FilePackageStore.class);
    private static final Pattern PACKAGE_ID = Pattern.compile("[A-Za-z0-9._-]{1,64}");
    /**
     * 包名 ↔ 交付序号（DB-143）：{@code DL%06d.sm4}。
     *
     * <p>位数上界取 14 = {@code delivery.delivery_no VARCHAR(16)} 去掉 {@code DL} 前缀后的容量：
     * 超界文件名若参与对齐，会把序号抬到列装不下的量级，此后取号必然 INSERT 失败（且对齐只增不减、
     * 跨重启粘滞），故超界名一律忽略。</p>
     */
    private static final Pattern PACKAGE_SEQUENCE = Pattern.compile("DL(\\d{6,14})\\.sm4");

    private final DeliveryProperties properties;
    private Path root;
    private boolean available;

    public FilePackageStore(final DeliveryProperties properties) {
        this.properties = properties;
    }

    @PostConstruct
    void init() {
        final String text = properties.getStorageRoot();
        if (text == null || text.isBlank()) {
            available = false;
            log.info("未配置存储根，文件交付不可用（API 交付不受影响）");
            return;
        }
        root = Paths.get(text).toAbsolutePath().normalize();
        try {
            Files.createDirectories(root);
        } catch (final IOException e) {
            log.error("交付包存储根不可创建: cause={}", e.getClass().getSimpleName());
            throw new IllegalStateException("交付包存储根不可创建");
        }
        if (!Files.isDirectory(root, LinkOption.NOFOLLOW_LINKS) || !Files.isWritable(root)) {
            throw new IllegalStateException("交付包存储根不可写");
        }
        available = true;
    }

    public boolean available() {
        return available;
    }

    /**
     * 存储根内既有加密包的最大交付序号（DB-143）：包名为 {@code DL%06d.sm4}，序号取自交付编号。
     *
     * <p>存储根是**持久目录**，而交付序号来自**数据库内序列表**：数据库重建（新环境 / 备份恢复 /
     * E2E 重建库）后序号从 1 重新开始，上一代残留包仍占用低号段。启动时以本方法的结果为序号下界，
     * 即可避免新交付命中「包已存在即拒」而首单必失败。无包、不可用或扫描失败均返回 0（不阻断启动）。</p>
     *
     * <p>只统计**存储根内的普通文件**（{@code NOFOLLOW_LINKS}，与同类路径判定同口径）：目录或指向根外的
     * 符号链接即使命名为 {@code DLxxxxxx.sm4} 也不参与对齐，避免由文件名抬高序号下界。</p>
     */
    public long maxPackageSequence() {
        if (!available) {
            return 0;
        }
        try (var files = Files.list(root)) {
            return files.filter(path -> Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS))
                    .map(path -> PACKAGE_SEQUENCE.matcher(path.getFileName().toString()))
                    .filter(Matcher::matches)
                    .mapToLong(matcher -> Long.parseLong(matcher.group(1)))
                    .max()
                    .orElse(0);
        } catch (final IOException e) {
            // fail-open：扫描失败按「无存量包」处理、不阻断启动（与 store/requirePath 的 fail-closed 不同口径）
            log.warn("交付包编号扫描失败，按无存量包处理: cause={}", e.getClass().getSimpleName());
            return 0;
        }
    }

    /** 原子写入加密包；失败抛 1009S0003（不含内容/路径出站）。 */
    public void store(final String packageId, final byte[] envelope) {
        final Path target = resolve(packageId);
        if (Files.exists(target, LinkOption.NOFOLLOW_LINKS)) {
            // 包标识唯一（DL 编号），存在即异常；禁止覆盖既有包（DB 恢复/序号回绕时防误删）
            throw new DeliveryBizException(DeliveryErrorCodes.PACKAGE_OPERATION_FAILED,
                    DeliveryErrorCodes.PACKAGE_OPERATION_FAILED_MESSAGE);
        }
        Path temp = null;
        try {
            temp = Files.createTempFile(root, "delivery-", ".tmp");
            Files.write(temp, envelope);
            try {
                Files.move(temp, target, StandardCopyOption.ATOMIC_MOVE);
            } catch (final AtomicMoveNotSupportedException e) {
                Files.move(temp, target);
            }
        } catch (final IOException e) {
            log.error("交付包写入失败: packageId={}, cause={}", packageId,
                    e.getClass().getSimpleName());
            if (temp != null) {
                try {
                    Files.deleteIfExists(temp);
                } catch (final IOException ignored) {
                    // best-effort：清理失败不影响判定
                }
            }
            throw new DeliveryBizException(DeliveryErrorCodes.PACKAGE_OPERATION_FAILED,
                    DeliveryErrorCodes.PACKAGE_OPERATION_FAILED_MESSAGE, e);
        }
    }

    /** 读取包路径（仅供流式下载）；缺失/不可读 → 1009S0003。 */
    public Path requirePath(final String packageId) {
        final Path path = resolve(packageId);
        if (!Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) {
            throw new DeliveryBizException(DeliveryErrorCodes.PACKAGE_OPERATION_FAILED,
                    DeliveryErrorCodes.PACKAGE_OPERATION_FAILED_MESSAGE);
        }
        return path;
    }

    /** 失败回滚（best-effort）。 */
    public void deleteQuietly(final String packageId) {
        try {
            Files.deleteIfExists(resolve(packageId));
        } catch (final IOException | RuntimeException e) {
            log.warn("交付包回滚删除失败: packageId={}", packageId);
        }
    }

    private Path resolve(final String packageId) {
        if (!available) {
            throw new DeliveryBizException(DeliveryErrorCodes.DELIVERY_DEPENDENCY_UNAVAILABLE,
                    DeliveryErrorCodes.DELIVERY_DEPENDENCY_UNAVAILABLE_MESSAGE);
        }
        if (packageId == null || !PACKAGE_ID.matcher(packageId).matches()) {
            throw new DeliveryBizException(DeliveryErrorCodes.PACKAGE_OPERATION_FAILED,
                    DeliveryErrorCodes.PACKAGE_OPERATION_FAILED_MESSAGE);
        }
        final Path path = root.resolve(packageId).normalize();
        if (!path.startsWith(root)) {
            throw new DeliveryBizException(DeliveryErrorCodes.PACKAGE_OPERATION_FAILED,
                    DeliveryErrorCodes.PACKAGE_OPERATION_FAILED_MESSAGE);
        }
        return path;
    }
}
