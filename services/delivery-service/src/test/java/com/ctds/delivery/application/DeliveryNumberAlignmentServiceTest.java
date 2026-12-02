package com.ctds.delivery.application;

import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import com.ctds.delivery.domain.DeliveryRepository;
import com.ctds.delivery.infrastructure.FilePackageStore;
import org.junit.jupiter.api.Test;
import org.springframework.boot.ApplicationArguments;

/**
 * 启动期序号对齐（DB-143）无容器单测：不依赖 Docker，覆盖对齐动作与失败语义。
 *
 * <p>DB-143 的唯一回归 IntegrationTest 受 {@code disabledWithoutDocker} 门控，本类给出等效的行为级
 * 兜底（对齐值来源 + 空根零动作 + DB 侧失败不吞），使缺陷修复在无容器环境也可回归。</p>
 */
class DeliveryNumberAlignmentServiceTest {

    private final ApplicationArguments args = mock(ApplicationArguments.class);

    /** 无存量包（空根/不可用 → 0）→ 不对序列表做任何写入。 */
    @Test
    void doesNothingWhenNoStoredPackage() {
        final FilePackageStore store = mock(FilePackageStore.class);
        when(store.maxPackageSequence()).thenReturn(0L);
        final DeliveryRepository repository = mock(DeliveryRepository.class);

        new DeliveryNumberAlignmentService(repository, store).run(args);

        verifyNoInteractions(repository);
    }

    /** 有存量包 → 以最大包序号为下界调用一次对齐（不得自行 +1/-1）。 */
    @Test
    void alignsToLargestStoredPackage() {
        final FilePackageStore store = mock(FilePackageStore.class);
        when(store.maxPackageSequence()).thenReturn(7L);
        final DeliveryRepository repository = mock(DeliveryRepository.class);

        new DeliveryNumberAlignmentService(repository, store).run(args);

        verify(repository).ensureDeliveryNoAtLeast(7L);
    }

    /** DB 侧失败语义定论：不吞异常（fail-fast，启动中止），避免把「对齐未生效」静默放过。 */
    @Test
    void repositoryFailureIsNotSwallowed() {
        final FilePackageStore store = mock(FilePackageStore.class);
        when(store.maxPackageSequence()).thenReturn(5L);
        final DeliveryRepository repository = mock(DeliveryRepository.class);
        doThrow(new IllegalStateException("seq table unavailable"))
                .when(repository).ensureDeliveryNoAtLeast(5L);

        assertThatThrownBy(() -> new DeliveryNumberAlignmentService(repository, store).run(args))
                .isInstanceOf(IllegalStateException.class);
    }
}
