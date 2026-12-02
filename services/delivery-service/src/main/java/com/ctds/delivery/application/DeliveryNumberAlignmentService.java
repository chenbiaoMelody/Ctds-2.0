package com.ctds.delivery.application;

import com.ctds.delivery.domain.DeliveryRepository;
import com.ctds.delivery.infrastructure.FilePackageStore;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.stereotype.Service;

/**
 * 启动期交付编号对齐（DB-143 / C-5.1 行为 1~2）。
 *
 * <p>包文件名为 {@code <交付编号>.sm4}，编号来自数据库序列表；存储根是持久目录。数据库重建后
 * 序号归零，而上一代残留包仍在低号段，第一次交付会命中「包已存在即拒」→ 500 `1009S0003`
 * （实测 2026-12-01：DL000002~DL000005 连续失败，越过残留后 DL000006 才成功）。</p>
 *
 * <p>处置：启动时以存储根内既有包的最大序号为下界抬升序列表（只增不减、幂等）。仅在存储根已配置
 * （{@code FilePackageStore#available()}）且确有存量包时动作；不对交付路径增加任何运行时开销，
 * 不改变编号形态、错误码与包「存在即拒」的防覆盖约束。</p>
 *
 * <p>已知边界：进程运行期间用 SQL 手工回退序号（或把存储根整体替换）不在本对齐范围内。</p>
 */
@Service
public class DeliveryNumberAlignmentService implements ApplicationRunner {

    private static final Logger log = LoggerFactory.getLogger(DeliveryNumberAlignmentService.class);

    private final DeliveryRepository repository;
    private final FilePackageStore packageStore;

    public DeliveryNumberAlignmentService(final DeliveryRepository repository,
            final FilePackageStore packageStore) {
        this.repository = repository;
        this.packageStore = packageStore;
    }

    @Override
    public void run(final ApplicationArguments args) {
        final long maxSequence = packageStore.maxPackageSequence();
        if (maxSequence <= 0) {
            return;
        }
        repository.ensureDeliveryNoAtLeast(maxSequence);
        log.info("交付编号已与存量包对齐: next_no >= {}", maxSequence);
    }
}
